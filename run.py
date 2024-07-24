import os
import re
import ast
import subprocess
import datetime

# This script aims to provide a list of success/failures corresponding to a given list of test names.
# As we report these results in a spreadsheet, we try to keep the results in order wrt to testsuite.txt but
# also up-to-date with the current tezt test defined in the codebase, so
# each new tests added in the code testsuite is added at the end of testsuite.txt and
# we keep references to unknow (eg. removed) tests.

# Fetch all the tests defined in tezt using the corresponding tags

ys = []

command = ['dune', 'exec', 'etherlink/tezt/tests/main.exe', '--', 'alpha', 'latest', '/flaky', '/threshold_encryption', '/slow', 'dal', '--list']

output_content = subprocess.run(command, capture_output=True, text=True).stdout

lines = output_content.splitlines()

for line in lines:
    match = re.match(r'\|\s*([^|]+?)\s*\|\s*(Alpha: [^|]+?)\s*\|\s*', line)
    if match:
        f = match.group(1).strip()
        n = match.group(2).strip()
        ys.append((f, n))

# If the testsuite file does not exists, then create it.

path = 'testsuite.txt'

if not os.path.exists(path):
    with open(path, 'w') as file:
        for y in ys:
            file.write(f"{y}\n")

# Retrieve current tests defined in the testsuite file

xs = []

with open(path, 'r') as file:
    for line in file:
        x = ast.literal_eval(line.strip())
        xs.append(x)

# Check if there are new tests

s1 = set(xs)
s2 = set(ys)

diff = s2 - s1

# If there are new tests, we add them at the end of to the 'testsuite.txt' file.

with open(path, 'a') as file:
    for x in diff:
        file.write(f"{x}\n")

if diff:
    print("please add these tests to the spreadsheet")
for x in diff:
    print(f"{x[1]}")

# We now run the tests, we are confident about the order

testsuite = []

with open(path, 'r') as file:
    for line in file:
        test = ast.literal_eval(line.strip())
        testsuite.append(test)

def get_header():
    branch_name = subprocess.run(['git', 'rev-parse', '--abbrev-ref', 'HEAD'], capture_output=True, text=True).stdout.strip()
    head_hash = subprocess.run(['git', 'rev-parse', 'HEAD'], capture_output=True, text=True).stdout.strip()
    current_date = datetime.datetime.now().strftime('%Y-%m-%d')
    return branch_name, head_hash, current_date

branch, head, date = get_header()

results=[
    branch,
    head,
    date
]

for test in testsuite:
    name = test[1]
    command = f'time timeout 300 dune exec etherlink/tezt/tests/main.exe -- --title "{name}" --verbose'
    print(f"{name}: ...")
    result = subprocess.run(command, shell=True, capture_output=True, text=True)
    if '[SUCCESS]' in result.stdout:
        print(f"{name}: SUCCESS")
        results.append("SUCCESS")
    elif 'No test found' in result.stderr:
        print(f"{name}: UNKNOWN")
        results.append("UNKNOWN")
    elif '[FAILURE]' in result.stdout:
        print(f"{name}: FAILURE")
        results.append("FAILURE")
    else:
        print(f"{name}: ERROR")
        results.append("ERROR")

with open("result.txt", 'w') as file:
    for x in results:
        file.write(f"{x}\n")
