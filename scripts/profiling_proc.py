#! /usr/bin/python3

import os
import re
import sys
from datetime import datetime, timedelta
from collections import defaultdict
from inspect import getframeinfo, stack

trace_on = False
n_fastest = 1
n_slowest = 2
n_fastest_nodes = 1
n_slowest_nodes = 2
n_drop_first = 8
slot_size = 1000  # Default slot size in ms
baker_file = 'baker_profiling.txt'
file_list = [
    "baker_profiling.txt",
    "mempool_profiling.txt",
    "block_validator_profiling.txt"

    # "chain_validator_profiling.txt",
    # "store_profiling.txt",
    # "rpc_server_profiling.txt",
    # "node_rpc_profiling.txt",
    # "nonce_profiling.txt",
    # "p2p_reader_profiling.txt",
    # "requester_profiling.txt",
    # "rpc_client_profiling.txt",
    # "op_worker_profiling.txt"
]

# select one of:
# - update_to_level_dur
# - prequorum_reached_dur
# - quorum_reached_dur
# - round_duration
round_metric = 'prequorum_reached_dur' 
baker_metric = 'update_to_level_dur' 

"""
this script parses profiling logs.
Round start with block name
Round types:
 - PQC - ok, QC - ok
 - PQC - ok, QC- NOK
 - PQC - NOK

Script algo:
 - select all rounds and collect ROUND METRIC
 - select rounds to follow and their prev's - accepted rounds
 - get BAKER info from prev round
 - for selected rounds only:
    - select nodes: baker, fastest, slowest. collect NODE METRIC
 - prepare search data: node -> rounds to collect logs for
 - print out data
    - align timeslots to block start timestamp
    - get data from prev block to have full view for round time slots

Speed ups:
 - skip parsing for rounds which are not in the accepted list
"""

def print_trace(level, s, b, n, f, end):
    caller = getframeinfo(stack()[2][0])
    print(": %4d %5s : " % (caller.lineno, level), end='')
    if b:
        print(f"{b} ", end='')
    if n:
        print(f"{n} ", end='')
    if f:
        print(f"{f} ", end='')
    print(f"[{caller.function}] : %s" % s, end=end)

def debug(s, b=None, n=None, f=None, end='\n'):
    if trace_on:
        print_trace("DEBUG", s, b, n, f, end)

def info(s, b=None, n=None, f=None, end='\n'):
    print_trace("INFO", s, b, n, f, end)

def error(s, b=None, n=None, f=None, end='\n'):
    print_trace("ERROR", s, b, n, f, end)

def fetch_blocks(folder_path, n_to_drop=5):
    blocks = []
    report_start = None
    report_start_delay = None
    baker_file_path = None
    for root, dirs, files in os.walk(folder_path):
        if not baker_file in files:
            debug(f"warning: skipping folder {root} as no baking logs in it")
            continue
        
        baker_file_path = os.path.join(root, baker_file)
        info("parsing", f=baker_file_path)
        with open(baker_file_path, 'r') as file:
            lines = file.readlines()

            for line in lines:
                # Example: report start: 2024-02-05T16:38:57.012-00:00                                            duration    own   timeslots: 1 sec * 20 slots                               acc_dur 
                timestamp_match = re.search(r'^report start: (\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}.\d+)-00:00', line)
                if timestamp_match:
                    report_start = datetime.strptime(timestamp_match.group(1), '%Y-%m-%dT%H:%M:%S.%f')
                    timestamp_line = line

                # Example: BMLaFDHaiesG6BB6iVG7W46hLgMxbFtWcAzkBkdA41Yzs18wUec 2024-02-16T07:22:45-00:00 .. 1        142    142  [ 142    0    0    0    0    0    0    0    0    0    0  ]     142   3% +264.240ms
                round_match = re.match(r'^(B\w{50})\s+(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2})-00:00 .*\s+([\-\d]+)\s+\[.*\]\s+', line)
                if round_match:
                    block_name = round_match.group(1)
                    block_start = datetime.strptime(round_match.group(2), '%Y-%m-%dT%H:%M:%S')
                    report_acc_dur = int(round_match.group(3))
                    # if blocks and blocks[-1]['block_name'] == block_name:
                    #     blocks[-1]['rounds'] += 1
                    #     error(f"round {blocks[-1]['rounds']}", b=block_name)
                    # else:
                    report_start_delay = report_start - block_start if report_start > block_start else -(block_start - report_start)
                    report_start_delay = int(report_start_delay.seconds*1000 + report_start_delay.microseconds/1000)
                    round_duration = report_acc_dur + report_start_delay
                    debug(f"appending block starting at {block_start}, delay={report_start_delay}", b=block_name)
                    blocks.append({
                        'block_name': block_name,
                        'block_start': block_start,
                        'round_dur' : round_duration,
                        'is_prequorum_reached': False,
                        'update_to_level_dur' : round_duration,
                        'prequorum_reached_dur' : round_duration,
                        'quorum_reached_dur' : round_duration,
                        'is_dropped' : False
                    })
                
                log_match = re.match(r'^ .{79}\s+\d+\s+\d+\s[\-\s\d]+\s+([\-\d]+)\s+\[[\-\s\dx]+\].*$', line)
                if log_match:
                    if 'do step with event \'prequorum reached\'' in line:
                        blocks[-1]['is_prequorum_reached'] = True
                        blocks[-1]['prequorum_reached_dur'] = int(log_match.group(1)) + report_start_delay
                    if 'do step with event \'quorum reached\'' in line:
                        blocks[-1]['quorum_reached_dur'] = int(log_match.group(1)) + report_start_delay
                    if 'perform action \'update to level\'' in line:
                        blocks[-1]['update_to_level_dur'] = int(log_match.group(1)) + report_start_delay

        break

    if not blocks:
        error(f"Blocks not found . Pattern: <block_name> <timestamp>", n=folder_path, f=baker_file)
        sys.exit(1)
    
    return (baker_file_path, blocks)

def update_baker_metric(blocks, b, n, baker_metric_type, value):
    old_value = None
    if baker_metric_type in blocks[b][n]['baker_metrics']:
        debug(f"{baker_metric_type}: offered value {value}, current={blocks[b][n]['baker_metrics'][baker_metric_type]}", b=b, n=n)
        old_value = blocks[b][n]['baker_metrics'][baker_metric_type]
        if value > blocks[b][n]['baker_metrics'][baker_metric_type]:
            blocks[b][n]['baker_metrics'][baker_metric_type] = value
            debug(f"{baker_metric_type} -> {value}", b=b, n=n)
    else:
        blocks[b][n]['baker_metrics'][baker_metric_type] = value
        debug(f"{baker_metric_type}: set to {value}", b=b, n=n)

def parse_log_line(blocks, current_round, line, node, range_start, range_end, report_start, keep_the_last=False):
    b=current_round['block_name']
    # Example:  do step with event 'new head proposal' ....................................... 1            0      0  [   0    0    0    0    0    0    0    0    0    0    0  ]      17 111% +16.633ms
    # Example:      wait for endorsements quorum ............................................... 1          1      1  [   0    0    0    0    x    0    0    0    0    0    0  ]    4186 102% +1s69.615ms
    log_match = re.match(r'^ .{79}\s+\d+\s+(\d+)\s[\-\s\d]+\s+([\-\d]+)\s+\[[\s\dx]+\].*$', line)
    if not log_match:
        error(f"no match: {line}")
        current_round['logs'].append(line)
        return
    log_duration = int(log_match.group(1))
    acc_dur = int(log_match.group(2))
    current_round['activity_dur'] = acc_dur # take the last value
    activity_start = report_start + timedelta(milliseconds=acc_dur - log_duration)
    activity_end = report_start + timedelta(milliseconds=acc_dur)

    if not is_in_range(range_start, range_end, activity_start, activity_end):
        debug(f"skip line out of range: {line}")
        return

    if 'inject block' in line:
        forge_match = re.match(r'^ \s+inject block (B\w{50}) .*', line)
        if forge_match:
            baked_block = forge_match.group(1)
            if baked_block not in blocks:
                info("Warning: block is not present in some baker files - skip baking record", b=baked_block)
            else:
                blocks[baked_block]['baker'] = node
                # current_round['is_baking'] = True
                debug(f"BAKER found, injected at {activity_end}", b=baked_block, n=node)
    if 'prequorum reached' in line:
        # current_round['is_prequorum_reached'] = True
        debug("VALID round", b=current_round['block_name'])

    if 'quorum reached' in line or \
        ('perform action' in line and not 'do nothing' in line) or \
        'do step with event' in line or \
        'inject endorsements' in line or \
        'inject block' in line or \
        'validate_block' in line or \
        log_duration >= ignoring_threshold:
        debug(f"KEEP: {line}", b=current_round['block_name'], n=node)
        if not current_round['is_last_line_important']:
            current_round['logs'][-1] = line
        else:
            current_round['logs'].append(line)
        current_round['is_last_line_important'] = True
    elif keep_the_last:
        if not current_round['is_last_line_important']:
            current_round['logs'][-1] = line
        else:
            current_round['logs'].append(line)
            current_round['is_last_line_important'] = False
    else:
        debug(f"DROP line: log_duration={log_duration}, {line}", end='')

    if 'perform action \'update to level\'' in line:
        update_baker_metric(blocks, b, node, 'update_to_level_dur', acc_dur + current_round['report_start_delay'])
    if 'do step with event \'prequorum reached\'' in line:
        update_baker_metric(blocks, b, node, 'prequorum_reached_dur', acc_dur + current_round['report_start_delay'])
    if 'do step with event \'quorum reached\'' in line:
        update_baker_metric(blocks, b, node, 'quorum_reached_dur', acc_dur + current_round['report_start_delay'])

def is_before_range(range_start, range_end, report_start, report_end):
    return report_end <= range_start

def is_after_range(range_start, range_end, report_start, report_end):
    return range_end <= report_start
    

def is_in_range(range_start, range_end, report_start, report_end):
    return report_start < range_end and range_start < report_end

def parse_log(blocks, selected_block_name, folder_path, file_name, ignoring_threshold):
    
    node = folder_path.split('/')[-1]
    debug(f"PARSING, accepting one block", b=selected_block_name, n=node, f=file_name)

    range_start = blocks[selected_block_name]['block_start']
    range_end = range_start + timedelta(milliseconds=blocks[selected_block_name]['round_dur'])

    file_path = os.path.join(folder_path, file_name)
    if not os.path.exists(file_path):
        error(f"file not found", f=file_path)
        sys.exit(1)

    current_round = None
    report_start = None
    timestamp_line = None
    skip_lines = False

    with open(file_path, 'r') as file:
        lines = file.readlines()

    # 3 types of lines:
    # - report start
    # - block start
    # - regular profiler line
    for line in lines:
        # Example: report start: 2024-02-05T16:38:57.012-00:00                                            duration    own   timeslots: 1 sec * 20 slots                               acc_dur 
        timestamp_match = re.search(r'^\w+ start: (\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}.\d+)-00:00', line)
        if timestamp_match:
            report_start = datetime.strptime(timestamp_match.group(1), '%Y-%m-%dT%H:%M:%S.%f')
            timestamp_line = line
            current_round = None
            continue

        if not timestamp_line:
            debug(f"warning: timeline start not found in file. Broken file format {line}", f=file_path, end='')
            continue
            
        if not current_round:
            # Example: received valid proposal BKutTBzzimLS ........................................... 1          2      0  [   2    0    0    0    0    0    0    0    0    0    0  ]       2 100% +10s342.340ms
            # Example: BMLaFDHaiesG6BB6iVG7W46hLgMxbFtWcAzkBkdA41Yzs18wUec 2024-02-16T07:22:45-00:00 .. 1        142    142  [ 142    0    0    0    0    0    0    0    0    0    0  ]     142   3% +264.240ms
            round_match = re.match(r'^[^\s].{79}\s+\d+\s+([\-\d]+)\s[\-\s\d]+\s+([\-\d]+)\s+\[[\s\dx]+\].*$', line)
            
            if not round_match and not skip_lines:
                info(f"warning: couldn't find the round start: {line}", n=folder_path, f=file_name, end='')
                continue

            block_name = None
            round_duration = None
            
            if round_match:
                round_duration = int(round_match.group(2))
            
                # Example: BMS9aVC7oR1kNCZrmckew6U7WzUdNXsxp85fxtTaQ8e8Sm7tCnR ............................ 1         1017    928  [ 987   30    0    0    0    0    0    0    0    0    0  ]    1017   6% +1s199.318ms
                # Example: BMZ1pKXS5tbGqX5q3SFze77Q8m85qhLtz9DziUueEDsmCgap3CH ............................ 1       1514  -7438  [ 857  657    0    0    0    0    0    0    0    0    0  ]    1514   6% +10s899.619ms
                # Example: BMLaFDHaiesG6BB6iVG7W46hLgMxbFtWcAzkBkdA41Yzs18wUec 2024-02-16T07:22:45-00:00 .. 1        142    142  [ 142    0    0    0    0    0    0    0    0    0    0  ]     142   3% +264.240ms
                block_match = re.match(r'^(B\w{50}|initialization)\s+.*', line)

                if block_match:
                    block_name = block_match.group(1)
                debug(f"found block, duration {round_duration}", b=block_name)
                    
                report_end = report_start + timedelta(milliseconds=round_duration)
                report_start_delay = 0
                if report_start < blocks[selected_block_name]['block_start']:
                    report_start_delay = blocks[selected_block_name]['block_start'] - report_start
                    report_start_delay = -int(report_start_delay.seconds*1000 + report_start_delay.microseconds/1000)
                else:
                    report_start_delay = report_start - blocks[selected_block_name]['block_start']
                    report_start_delay = int(report_start_delay.seconds*1000 + report_start_delay.microseconds/1000)
                        
                if is_after_range(range_start, range_end, report_start, report_end):
                    debug(f"found logs after selected range. Stop file processing on block", b=block_name, n=node, f=file_name) 
                    return
                if is_before_range(range_start, range_end, report_start, report_end):
                    debug(f"dropping round before the range: started at {report_start} for {round_duration} before {range_start}", b=block_name)
                    skip_lines = True
                    continue
                debug(f"collecting block in the range:   started at {report_start} for {round_duration} for {range_start}", b=block_name, n=node, f=file_name)
                debug(f"report_start_delay={report_start_delay} report_start={report_start} selected start={blocks[selected_block_name]['block_start']}",b=block_name, n=node)
                        
                skip_lines = False
                round_dur = int(round_duration) + report_start_delay
                
                current_round = {
                    'node': node,
                    'block_name': block_name,
                    'report_start': report_start,
                    'report_start_delay': report_start_delay,
                    'activity_dur': int(round_duration),          # will be replaced with the last line of accumulated duration time when known
                    'logs': [timestamp_line, line],
                    'is_last_line_important': True
                }
                debug(f"ADDING round", b=block_name, n=node, f=file_name)
                init_block_for_file(blocks, block_name, node)
                init_block_for_file(blocks, selected_block_name, node, file_name, round_data=current_round)
                update_baker_metric(blocks, block_name, node, 'round_dur', round_dur)
                continue
        if line[0]=='B':
            error(f"block not parsed:\n{line}", f=file_path, end='')
            sys.exit(1)
        if skip_lines:
            continue
        if current_round:
            keep_the_last = report_start < blocks[selected_block_name]['block_start']
            parse_log_line(blocks, current_round, line, node, range_start, range_end, report_start, keep_the_last)
    if file_name == baker_file:
        if not blocks[selected_block_name][node][file_name]:
            error(f"block is not found. Either select another block or it is a bug. Stop", b=b, n=folder_path, f=file_name)
            sys.exit(1)

def validate_folder(folder_path):
    if not os.path.isdir(folder_path):
        error(f"Folder not found. Stop.", n=folder_path)
        sys.exit(1)
     
    baker_files = 0
    for root, dirs, files in os.walk(folder_path):
        folder_match=re.search(r'.*/baker-\d+-[^\/]+$',root)
        if folder_match:
            if 'baker_profiling.txt' in files:
                baker_files += 1
                continue
            error(f"Critical file not found. Broken file structure. Stop.", n=root, f=baker_profiling.txt)
            sys.exit(1)
    if not baker_files:
        error(f"Baker folders not found in {folder_path}. Check the path. Stop.")
        sys.exit(1)

def validate_preselected_blocks(blocks, preselected_blocks, first_parsed_baker_file):
    if not preselected_blocks:
        return
    for b in preselected_blocks:
        if b not in blocks:
            error(f"this preselected block is not found. Stop", b=b, f=first_parsed_baker_file)
            sys.exit(1)

def init_block_for_file(blocks, block_name, node=None, file=None, round_data=None):
    if not block_name in blocks:
        blocks[block_name] = {}
    if node and not node in blocks[block_name]:
        blocks[block_name][node] = {}
        blocks[block_name][node]['baker_metrics'] = {}
    if file:
        if not file in blocks[block_name][node]:
            blocks[block_name][node][file] = {}
            blocks[block_name][node][file]['round_data'] = [round_data]
        else:
            blocks[block_name][node][file]['round_data'].append(round_data)
    
def init_missing_baker_metrics(blocks, nodes, b):
    for n in nodes:
        for baker_metric in ['update_to_level_dur', 'prequorum_reached_dur', 'quorum_reached_dur']:
            baker_metrics = blocks[b][n]['baker_metrics']
            if not baker_metric in baker_metrics:
                info(f"adding {baker_metric} = {baker_metrics['round_dur']}", b=b, n=n)
                baker_metrics[baker_metric] = baker_metrics['round_dur']
                    

# returns list of rounds sorted by block time
def select_blocks(blocks, preselected_blocks):
    
    blocks_sorted_by_acc_dur = sorted(blocks.keys(), key=lambda b: blocks[b][round_metric])
    blocks_sorted_by_acc_dur = [b for b in blocks_sorted_by_acc_dur if blocks[b]['is_prequorum_reached'] and not blocks[b]['is_dropped']]
    info(f"blocks by {round_metric}:")
    info(f"min duration - {blocks[blocks_sorted_by_acc_dur[0]][round_metric]} ..", b=blocks_sorted_by_acc_dur[0])
    info(f"max duration - {blocks[blocks_sorted_by_acc_dur[-1]][round_metric]}, total {len(blocks_sorted_by_acc_dur)}", b=blocks_sorted_by_acc_dur[-1])

    if not preselected_blocks:
        selected_blocks = [
            b for b in blocks_sorted_by_acc_dur[:n_fastest]] + [
            b for b in blocks_sorted_by_acc_dur[-n_slowest:]
        ]
    else:
        selected_blocks = sorted(preselected_blocks, key=lambda b: blocks[b]['block_start'])

    info(f"selected blocks: {len(selected_blocks)}")
    for b in selected_blocks:
        info(f"selected block started at {blocks[b]['block_start']} {round_metric}={blocks[b][round_metric]}", b=b)
    return selected_blocks

def is_not_a_baker(blocks, b, n, looking_for="<undef>"):
    if not 'prequorum_reached_dur' in blocks[b][n]['baker_metrics']: # FIXME -we rely that this metric is not in the list if prequorum is not reached but set it to round_dur
        info(f"looking for {looking_for}: skip - prequorum not reached", b=b, n=n)
    if blocks[b]['baker'] == n:
        debug(f"looking for {looking_for}: skip - baker", b=b, n=n)
        return False
    debug(f"{looking_for} node: {baker_metric}={blocks[b][n]['baker_metrics'][baker_metric]}", b=b, n=n)
    return True

def select_nodes(blocks, nodes, b, n_top, n_low):
    # nodes = [n for n in nodes if "baker-" in n]
    # for n in nodes:
    #     if not baker_metric in blocks[b][n]['baker_metrics']:
    #         blocks[b][n]['baker_metrics'][baker_metric] = blocks[b][n]['baker_metrics']['round_dur']
    nodes = sorted(nodes, key=lambda n: blocks[b][n]['baker_metrics'][baker_metric])
    info(f"bakers by {baker_metric}: {nodes[0]} : {blocks[b][nodes[0]]['baker_metrics'][baker_metric]} .. "
         f"{nodes[1]} : {blocks[b][nodes[1]]['baker_metrics'][baker_metric]}, total {len(nodes)}", b=b)

    top_fastest = []
    top_slowest = []
    
    for n in nodes:
        if not is_not_a_baker(blocks, b, n, "fastest"):
            continue
        top_fastest.append(n)
        if len(top_fastest) == n_top:
            break

    for n in reversed(nodes):
        if n == top_fastest[-1]:
            info(f"warning: stop looking for slowest. small number of nodes", b=b, n=n)
            break # already in the list of fastest
        if not is_not_a_baker(blocks, b, n, "slowest"):
            continue
        top_slowest.append(n)
        if len(top_slowest) == n_low:
            break
    return (top_fastest, top_slowest)

def print_round_for_file(round_data, block_name, node, file, block_start):
    l = round_data['logs']
    if len(l) <= 2:
        return [file]
    report_start=round_data['report_start']
    report_start_delay = round_data['report_start_delay']
    print(f"[+] {file.split('.')[0].upper()}   {os.path.join(folder_path, node, file)} activity duration={round_data['activity_dur']}")
    diff_sec = (report_start.second - block_start.second + 60) % 60
    slots_per_sec = 1000.0 / slot_size
    shift = int(diff_sec * slots_per_sec)
    debug(f"shift={shift} diff={diff_sec} slot_size={slot_size}")
    if report_start < block_start:
        shift=-int((60-diff_sec) * slots_per_sec)
    debug(f"shifting by {shift} slots: report_start_before_block_start={report_start < block_start}")

    for log in l:
        # shift right to adjust to logs in one round
        # Example:   perform action 'inject preendorsements' ...................................... 1         1105      0  [ 100 1000    5    0    0    0    0    0    0    0    0  ]    1106  14% +1.516ms
        log_match = re.match(r'(^[Bl\s]+.*\s+[\-\s\d]+\s+)([\-\d]+)(\s+\[)([\-\d\sx]+\])(.*$)', log)
        # Example: report start: 2024-02-05T16:38:57.012-00:00                                            duration    own   timeslots: 1 sec * 20 slots                               acc_dur 
        timestamp_match = re.search(r'^(\w+ start: (\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}.\d+)-00:00)', log)

        if log_match:
            header = log_match.group(1)
            acc_dur = log_match.group(2)
            bracket = log_match.group(3)
            slots = log_match.group(4)
            tail = log_match.group(5)
            print(header, end='')
            print(acc_dur, end='')
            print(bracket, end='')
            if shift > 0:
                for s in range(shift):
                    print("   > ", end='')
            elif shift <0:
                slots = slots[(-shift*5):]
            print(slots, end='')
            print(" %5d " % (int(acc_dur) + report_start_delay), end='')
            if shift >= 0:
                print(tail)
            else:
                print()
        elif timestamp_match:
            print("%s  delay to block start %-6d             duration    own   subs    end" % (timestamp_match.group(1), report_start_delay))
        else:
            print(f"Warning: no match for log line:\n{log}", end='')  # Preserve indentation
            
    return []

def print_round_for_node(blocks, block_name, node, file_list):
    block_start = blocks[block_name]['block_start']
    
    files_no_logs = []
    files_only_block_name = []
    debug(f"baker_metric={baker_metric}", b=block_name, n=node)
    print(f"\n{node}: baker metric {baker_metric}={blocks[block_name][node]['baker_metrics'][baker_metric]}")
    if node == blocks[block_name]['baker']:
        print(f"Baker")
    for file in file_list:
        if file not in blocks[block_name][node]:
            files_no_logs.append(file)
            continue
        for round_data in blocks[block_name][node][file]['round_data']:
            file_only_block_name = print_round_for_file(round_data, block_name, node, file, block_start)
            files_only_block_name.extend(file_only_block_name)
    if(files_no_logs):
        print(f"files without logs for the block: {sorted(files_no_logs)}")
    if(files_only_block_name):
        print(f"only the block name in the logs:  {sorted(set(files_only_block_name))}")

def print_selected_block(blocks, block_name, file_list):
    print(f"\nSelected block: {block_name}")
    baker = blocks[block_name]['baker']
    print(f"\nRound metric {round_metric}: {blocks[block_name][round_metric]} ms, block start {blocks[block_name]['block_start']}")
    print("=========================================================================")
    
    for node in blocks[block_name]['selected_nodes']:
        print_round_for_node(blocks, block_name, node, file_list)

def handle_logs_for_cluster_test(folder_path, ignoring_threshold, preselected_blocks):
    """
     - find node list (list of baker folders)
     - parse first baker_profiling log
        - round id
        - duration
        - is_baker
        - timestamp
        - acc_dur for "inject preendorsements "
     - find fastest and slowest rounds from baker_profiling log
     - parse logs for all bakers
     - select bakers/nodes for fastest and slowest rounds
        - find fastest and 2 slowest endorsers, find baker
     - parse logs for selected nodes
     - print result:
        - fastest & slowest rounds
            - round duration
                - baker
                    - files
                - fastest, slowest
                    - files
    data: 
        [round][nodeId]
    """
    validate_folder(folder_path)
    nodes = [n for n in os.listdir(folder_path) if "baker-" in n]

    first_parsed_baker_file, blocks_sorted = fetch_blocks(folder_path)
    info("blocks by block start time:")
    info(f"starts at {blocks_sorted[1]['block_start']} .. ", b=blocks_sorted[1]['block_name'])
    info(f"ends at   {blocks_sorted[-1]['block_start']}, total {len(blocks_sorted)}", b=blocks_sorted[-1]['block_name'])

    if not blocks_sorted:
        error("No baker profiling files found.")
        sys.exit(1)

    blocks = { b['block_name']:b for b in blocks_sorted }
    first_dropped_blocks = [r['block_name'] for r in blocks_sorted[:n_drop_first]]
    for b in first_dropped_blocks:
        blocks[b]['is_dropped'] = True

    validate_preselected_blocks(blocks, preselected_blocks, first_parsed_baker_file)

    info(f"FIRST rounds dropped: {first_dropped_blocks}")

    selected_blocks = select_blocks(blocks, preselected_blocks)

    for b in selected_blocks:
        print()
        for root, dirs, files in os.walk(folder_path):
            if not baker_file in files:
                debug(f"warning: skipping folder as no baking logs in it: {root}")
                continue
            node = root.split('/')[-1]
            parse_log(blocks, b, root, baker_file, ignoring_threshold)        
        
        if 'baker' not in blocks[b]:
            error(f"BAKER not found - Exit", b=b)
            sys.exit(1)
        baker = blocks[b]['baker']
        info(f"baker   node: {baker_metric}={blocks[b][baker]['baker_metrics'][baker_metric]}", b=b, n=baker)
        for file in [f for f in file_list if f != baker_file]:
            parse_log(blocks, b, folder_path+"/"+baker, file, ignoring_threshold)
        
        init_missing_baker_metrics(blocks, nodes, b)
        fastest_nodes, slowest_nodes = select_nodes(blocks, nodes, b, n_fastest_nodes, n_slowest_nodes)
        blocks[b]['selected_nodes'] = [baker] + fastest_nodes + slowest_nodes
        info(f"fastest={fastest_nodes}, slowest={slowest_nodes}", b=b)
        for n in fastest_nodes+slowest_nodes:
            for file in [f for f in file_list if f != baker_file]:
                parse_log(blocks, b, folder_path+"/"+n, file, ignoring_threshold)

        print()
        print_selected_block(blocks, b, file_list)


if __name__ == "__main__":
    if len(sys.argv) < 3:
        print("Usage: profiler_proc.py [slot_size] <folder_path> <ignoring_threshold> [block1 block2 ...]")
        print("""
slot_size - size of the time slot in ms in the profiling logs; default is 1000
folder_path - path to the folder with profiler logs
ignoring_threshold - skip the lines with duration below the threshold.
[block1 block2 ...] - optional list of blocks as single-word strings. If not provided, blocks will be selected automatically.

This script takes data about the blocks from a random baker.
Then it filters and prints out:
- top slowest rounds
- top fastest rounds
Then for each round it prints profiling data from several bakers: baker, fastest, slowest.
""")
        sys.exit(1)

    slot_size = 1000  # Default slot size in ms
    folder_path = None
    ignoring_threshold = None
    preselected_blocks = []
    if len(sys.argv) > 2:
        if len(sys.argv) > 3 and sys.argv[1].isdigit():
            slot_size = int(sys.argv[1])
            folder_path = sys.argv[2]
            ignoring_threshold = float(sys.argv[3])
            preselected_blocks = sys.argv[4:]
        else:
            folder_path = sys.argv[1]
            ignoring_threshold = float(sys.argv[2])
            preselected_blocks = sys.argv[3:]

    # folder_path = sys.argv[1]
    # ignoring_threshold = float(sys.argv[2])
    # preselected_blocks = []
    # if len(sys.argv) > 3:
    #     preselected_blocks = sys.argv[3:]
    
    info(f"folder_path={folder_path}")
    info(f"slot_size={slot_size}")
    info(f"ignoring_threshold={ignoring_threshold}")
    info(f"preselected_blocks={preselected_blocks}")

    # https://patorjk.com/software/taag font name: Big
    header = """
    ____                ____ _  __ _                  __                   
   / __ \ _____ ____   / __/(_)/ /(_)____   ____ _   / /____   ____ _ _____
  / /_/ // ___// __ \ / /_ / // // // __ \ / __ `/  / // __ \ / __ `// ___/
 / ____// /   / /_/ // __// // // // / / // /_/ /  / // /_/ // /_/ /(__  ) 
/_/    /_/    \____//_/  /_//_//_//_/ /_/ \__, /  /_/ \____/ \__, //____/  
                                         /____/             /____/         
"""

    print(header)
    
    handle_logs_for_cluster_test(folder_path, ignoring_threshold, preselected_blocks)
