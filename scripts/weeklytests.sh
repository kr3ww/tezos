#!/usr/bin/env bash
set -x
# This script is used to run the weekly tests for the project.

# Options are:
# -h  Show help
# -i  Initialize the tests at beginning of the week
# -d <n> Run the tests for day n of the week
# -r <n> print report for day n of the week

#####
### cycle 253
## ./octez-client rpc get /chains/main/blocks/32449/context/delegates/tz1dLG2tSWJzYXRNEeQQWoYpF5rCB5WF33yT
##
## { "full_balance": "600927048899", "current_frozen_deposits": "604823383638",
##  "frozen_deposits": "602236731061", "staking_balance": "630959049609",
##  "delegated_contracts":
##    [ "tz1dLG2tSWJzYXRNEeQQWoYpF5rCB5WF33yT",
##      "tz1Sta5sAAHotnBvcecV2Cr41c4Uczv23TvT",
##      "tz1STa3McBCrYBXvcA5bCW4KFQQxCQyxDnXG",
##      "tz1STA4fbG657scmYahaLnFSxz4s2MqzH2bY" ],
##  "delegated_balance": "30032000710",
##  "min_delegated_in_current_cycle": "26135665971", "deactivated": false,
##  "grace_period": 256, "pending_denunciations": true,
##  "total_delegated_stake": "4032003264", "staking_denominator": "4000000000",
##  "voting_power": "630959049609", "remaining_proposals": 20,
##  "active_consensus_key": "tz1dLG2tSWJzYXRNEeQQWoYpF5rCB5WF33yT" }

# The script will be used as follows:
function help() {
    echo "Usage: $0 [options]"
    echo "Options:"
    echo "  -h  Show help"
    echo "  -w <weeklynet>  Set the weeklynet to use"
    echo "  -n  Initialize the tests at beginning of the week"
    echo "  -b  Initialize the baker at beginning of the week"
    echo "  -B  Start the secondary baker"
    echo "  -N  Start the third node"
    echo "  -c  Connect the secondary node to the third node"
    echo "  -t  Double bake node"
    echo "  -d <n> Run the tests for day n of the week"
    echo "  -r <n> Print report for day n of the week"
    echo "  -D  Print double bake commands"
    echo "  -a  Start the accuser on the third node"
}

weeklynet=""
report_file="report.md"

# initialize the tests at the beginning of the week
function init_node() {

    echo "Initializing the tests for the week"
    # Initialize the tests
    # check octez is compiled (if ./octez-node  and ./octez-client are present)
    [ -f ./octez-node ] && [ -f ./octez-client ] && echo "octez is compiled" || echo "octez is not compiled"

    # download a fresh snapshot from teztnets
    #wget -O snapshot_file https://snapshots.eu.tzinit.org/weeklynet/rolling

    # create weekly data-dir
    data_dir="datadir_$weeklynet"
    rm -rf "$data_dir"
    mkdir "$data_dir"

    # import octez snapshot
    ./octez-node config init --data-dir "$data_dir" --network https://teztnets.com/"$weeklynet"
    ##./octez-node snapshot import snapshot_file --data-dir "$data_dir" --no-check

    #copy test wallet
    wallet_dir=~/octez_teztnets_wallet_"$weeklynet"
    rm -rf "$wallet_dir"
    cp -r ~/octez_teztnets_wallet "$wallet_dir"

    client="./octez-client -d $wallet_dir"

    # start the main node
    ./octez-node run --data-dir "$data_dir" --rpc-addr 127.0.0.1:8732

    # wait for delegate to be activated

    # delegate and stake to delegate1 with 2 out of 5 staker accounts

    # delegate and stake to delegate2 with 3 out of 5 staker accounts

}

function stake() {
    wallet_dir=~/octez_teztnets_wallet_"$weeklynet"
    client="./octez-client -d $wallet_dir"
    pkh=$($client -d "$wallet_dir" show address "$2" | grep Hash | grep -oE '[^ ]+$')
    staked_balance_before=$($client rpc get /chains/main/blocks/head/context/contracts/"$pkh"/staked_balance)
    output=$(echo "" | $client stake "$1" for "$2")
    line=$(echo "$output" | grep "found in block")
    block=$(sed -e 's/.*block: \(.*\) (.*/\1/' <<<"$line")
    staked_balance_after=$($client rpc get /chains/main/blocks/head/context/contracts/"$pkh"/staked_balance)
    operation_receipt=$($client rpc get /chains/main/blocks/"$block"/operations/3)
    date=$((2 + $(date +%u)))
    cat <<EOF >>report_"$weeklynet"_day_"$date".md
### Stake $1 tez for $2
- Observe staked balance before
\`\`\`
octez-client rpc get /chains/main/blocks/head/context/contracts/"$pkh"/staked_balance

$staked_balance_before
\`\`\`

- Stake $1 tez for $2

\`\`\`
octez-client stake $1 for $2

$output

\`\`\`

- Observe staked balance after
\`\`\`
octez-client rpc get /chains/main/blocks/head/context/contracts/"$pkh"/staked_balance

$staked_balance_after
\`\`\`
- Observe operation receipt
\`\`\`
client rpc get /chains/main/blocks/$block/operations/3


$operation_receipt
\`\`\`

EOF
}

# [report_unstake staker_alias] generates a report for the unstake request of the staker
function report_unstake() {
    unstaker=$1

    if [ -f "$report_file" ]; then
        cat "$report_file" >>"$report_file".bak
    fi

    wallet_dir=~/octez_teztnets_wallet_"$weeklynet"
    client="./octez-client -d $wallet_dir"
    # get unstake requests for unstaker
    #pkh=$($client -d ../octez_teztnets_wallet_weeklynet-2024-02-21/ show address "$1" | grep Hash | grep -oE '[^ ]+$')
    pkh=$1
    if [ "$($client rpc get /chains/main/blocks/head/context/contracts/"$pkh"/unstake_requests | jq .finalizable)" = null ]; then
        echo "No unstake request for $unstaker"
        return
    else

        request_cycle=$($client rpc get /chains/main/blocks/head/context/contracts/"$pkh"/unstake_requests | jq .unfinalizable[0].cycle)
        if request_cycle = null; then
            request_cycle=$($client rpc get /chains/main/blocks/head/context/contracts/"$pkh"/unstake_requests | jq .finalizable[0].cycle)
        fi
        output1=$($client rpc get /chains/main/blocks/head/context/contracts/"$pkh"/unstake_requests | jq)
        output2=$($client rpc get /chains/main/blocks/$(((request_cycle + 1) * 128))/context/contracts/"$pkh"/unstake_requests | jq)
        output3=$($client rpc get /chains/main/blocks/$(((request_cycle + 5) * 128))/context/contracts/"$pkh"/unstake_requests | jq)

        cat <<EOF
### Unstake requests for $unstaker
- Observe current status
\`\`\`
octez-client rpc get /chains/main/blocks/head/context/contracts/"$pkh"/unstake_requests

"$output1"
\`\`\`
Using this shows the current status of the unstake request and the cycle of the request which can be used to follow the progress of the request over time.
- Observe status at block in cycle following request_cycle
\`\`\`
octez-client rpc get /chains/main/blocks/$(((request_cycle + 1) * 128))/context/contracts/"$pkh"/unstake_requests
"$output2"
\`\`\`
- Observe status at block in 5 cycles following request_cycle
\`\`\`
octez-client rpc get /chains/main/blocks/$(((request_cycle + 5) * 128))/context/contracts/"$pkh"/unstake_requests
"$output3"
\`\`\`
Note that the unstake request state changed from unfinalizable to finalizable
EOF
    fi
}

function delegate_report() {
    date=$((2 + $(date +%u)))
    date=$((2 + $(date +%u)))
    report_file=report_"$weeklynet"_day_"$date".md
    wallet_dir=~/octez_teztnets_wallet_"$weeklynet"
    client="./octez-client -d $wallet_dir"

    delegate1_pkh=tz1dLg1FCT9HahvrfjsjyRdg3io5BjuRHCYk
    delegate2_pkh=tz1dLG2tSWJzYXRNEeQQWoYpF5rCB5WF33yT

    st_params1=$($client rpc get /chains/main/blocks/head/context/delegates/"$delegate1_pkh"/active_staking_parameters)
    st_params2=$($client rpc get /chains/main/blocks/head/context/delegates/"$delegate2_pkh"/active_staking_parameters)

    dlg1_infos=$($client rpc get /chains/main/blocks/head/context/delegates/"$delegate1_pkh")
    dlg2_infos=$($client rpc get /chains/main/blocks/head/context/delegates/"$delegate2_pkh")

    cat <<EOF >>"$report_file"
# Delegates 

## delegate1

### Staking parameters:
octez-client rpc get /chains/main/blocks/head/context/delegates/"$delegate1_pkh"/active_staking_parameters

$st_params1

### Delegate infos:

octez-client rpc get /chains/main/blocks/head/context/delegates/"$delegate1_pkh"

$dlg1_infos

## delegate2

### Staking parameters:

octez-client rpc get /chains/main/blocks/head/context/delegates/"$delegate2_pkh"/active_staking_parameters

$st_params2

### Delegate infos:

octez-client rpc get /chains/main/blocks/head/context/delegates/"$delegate2_pkh"

$dlg2_infos

EOF
}

function stakers_report() {
    date=$((2 + $(date +%u)))
    report_file=report_"$weeklynet"_day_"$date".md
    wallet_dir=~/octez_teztnets_wallet_"$weeklynet"
    client="./octez-client -d $wallet_dir"

    staker1_pkh=tz1StA1g3ZuXALEcSYnh5bGFpv6mUg1SYd9Q
    staker2_pkh=tz1STA2CG3Z7XGKCcmWkuYbbBjQYQcVmgJ6C
    staker3_pkh=tz1STa3McBCrYBXvcA5bCW4KFQQxCQyxDnXG
    staker4_pkh=tz1STA4fbG657scmYahaLnFSxz4s2MqzH2bY
    staker5_pkh=tz1Sta5sAAHotnBvcecV2Cr41c4Uczv23TvT

    echo "# Stakers" >>"$report_file"

    for staker_pkh in "$staker1_pkh" "$staker2_pkh" "$staker3_pkh" "$staker4_pkh" "$staker5_pkh"; do
        staker_infos=$($client rpc get /chains/main/blocks/head/context/contracts/"$staker_pkh")
        staker_staked_balance=$($client rpc get /chains/main/blocks/head/context/contracts/"$staker_pkh"/staked_balance)
        report_unstake=$(report_unstake "$staker_pkh")
        cat <<EOF >>"$report_file"
# Staker $staker_pkh

## Infos

\`\`\`
octez-client rpc get /chains/main/blocks/head/context/contracts/"$staker_pkh"

$staker_infos
\`\`\`

## Staked balance

\`\`\`
octez-client rpc get /chains/main/blocks/head/context/contracts/"$staker_pkh"/staked_balance

$staker_staked_balance
\`\`\`


## Unstake requests

$report_unstake


EOF
    done

}

# double baking:
# export a snapshot juste before a block baked by the delegate
# start a secondary node in private mode from this snapshot
# start a secondary baker and inject a block in the new node
# start a third node
# connect the secondary node to the third node
# optionally run an accuser on the third node
function double_bake_node() {

    data_dir="datadir_$weeklynet"

    level=$(./octez-client rpc get /chains/main/blocks/head/header/ | jq .level)
    delegate_pkh=\"tz1dLG2tSWJzYXRNEeQQWoYpF5rCB5WF33yT\"
    echo "Looking for a block baked by delegate $delegate_pkh at level $level"
    while true; do
        echo "Checking level $level"
        dlgt_level=$(./octez-client rpc get /chains/main/blocks/"$level" | jq .metadata.baker)
        echo "Delegate at level $level is $dlgt_level"
        if [ "$dlgt_level" = "$delegate_pkh" ]; then
            echo "Block baked by delegate at level $level"
            break
        fi
        level=$((level - 1))
    done
    level=$((level - 1))
    echo "Exporting snapshot at level $level"
    rm -f snapshot_before_double_bake.rolling
    ./octez-node snapshot export --data-dir "$data_dir" --block="$level" --rolling snapshot_before_double_bake.rolling
    echo "Snapshot exported for level $level"
    sleep 2
    # prepare secondary node data-dir
    secondary_data_dir="datadir_secondary_$weeklynet"
    rm -rf "$secondary_data_dir"
    mkdir "$secondary_data_dir"
    # import snapshot
    ./octez-node config init --data-dir "$secondary_data_dir" --network https://teztnets.com/"$weeklynet"
    ./octez-node snapshot import snapshot_before_double_bake.rolling --data-dir "$secondary_data_dir" --no-check

    echo "Starting secondary node"
    ./octez-node run --data-dir "$secondary_data_dir" --rpc-addr 127.0.0.1:8733 --net-addr 127.0.0.1:9733 --connections 1 --no-bootstrap-peers --bootstrap-threshold 0
}

function double_baker_baker() {

    secondary_data_dir="datadir_secondary_$weeklynet"
    wallet_dir=~/octez_teztnets_secondary_wallet_"$weeklynet"
    cp -r ~/octez_teztnets_wallet "$wallet_dir"

    level=$(./octez-client -E http://127.0.0.1:8733 rpc get /chains/main/blocks/head/header/ | jq .level)
    echo "Will try to bake block after level $level"
    echo "Starting secondary baker"
    #./octez-client -E http://127.0.0.1:8733 -d "$wallet_dir" bake for delegate2 --minimal-timestamp --force
    ./octez-baker-alpha -E http://127.0.0.1:8733 -d "$wallet_dir" run with local node "$secondary_data_dir" delegate2 --liquidity-baking-toggle-vote pass --adaptive-issuance-vote on
}

function start_third_node() {

    secondary_data_dir="datadir_secondary_$weeklynet"
    data_dir="datadir_third_$weeklynet"
    rm -rf "$data_dir"
    mkdir "$data_dir"
    # import snapshot
    ./octez-node config init --data-dir "$data_dir" --network https://teztnets.com/"$weeklynet"
    ./octez-node snapshot import snapshot_before_double_bake.rolling --data-dir "$data_dir" --no-check

    echo "Starting third node"
    ./octez-node run --data-dir "$data_dir" --rpc-addr 127.0.0.1:8734 --net-addr 127.0.0.1:9734
}

function start_third_node_accuser() {
    ./octez-accuser-alpha -E http://127.0.0.1:8734 run -K
}

function connect_secondary_to_third_node() {

    data_dir="datadir_$weeklynet"
    wallet_dir=~/octez_teztnets_secondary_wallet_"$weeklynet"
    #secondary_data_dir="datadir_secondary_$weeklynet"
    client="./octez-admin-client -d $wallet_dir -E http://localhost:8733"

    echo "Connecting secondary node to third node"

    $client trust address 127.0.0.1:9734
    #    ~$client trust address 127.0.0.1:9732
    #$client connect address 127.0.0.1:9732
    $client connect address 127.0.0.1:9734

}

function init_baker() {

    # check octez is compiled (if ./octez-node  and ./octez-client and ./octez-baker-alpha are present)
    [ -f ./octez-node ] && [ -f ./octez-client ] && [ -f ./octez-baker-alpha ] && echo "octez is compiled" || echo "octez is not compiled"

    data_dir="datadir_$weeklynet"
    wallet_dir=~/octez_teztnets_wallet_"$weeklynet"
    client="./octez-client -d $wallet_dir"

    # allocate funds to delegate1 and delegate2
    #echo "" | $client transfer 400000 from mathias_test1 to delegate1 --burn-cap 0.257
    #echo "" | $client transfer 400000 from mathias_test1 to delegate2 --burn-cap 0.257

    echo "" | $client register key delegate1 as delegate
    #stake 100000 delegate1
    #$client set delegate parameters for delegate1 --edge-of-baking-over-staking 1 --limit-of-staking-over-baking 0.1

    #echo "" | $client register key delegate2 as delegate
    #stake 399000 delegate2
    #$client set delegate parameters for delegate2 --edge-of-baking-over-staking 0.1 --limit-of-staking-over-baking 5

    # start baker for all keys
    ./octez-baker-alpha -d "$wallet_dir" run with local node "$data_dir" --liquidity-baking-toggle-vote pass --adaptive-issuance-vote on
}

# Wednesday
function day1() {

    echo "Running the tests for day 1 of the week"
    wallet_dir=~/octez_teztnets_wallet_"$weeklynet"

    client="./octez-client -d $wallet_dir"
    # Prepare stakers acounts
    # staker 1
    echo "" | $client transfer 10000 from mathias_test1 to staker1 --burn-cap 0.257
    # staker 2
    echo "" | $client transfer 10000 from mathias_test1 to staker2 --burn-cap 0.257
    # staker 3
    echo "" | $client transfer 10000 from mathias_test1 to staker3 --burn-cap 0.257
    # staker 4
    echo "" | $client transfer 10000 from mathias_test1 to staker4 --burn-cap 0.257
    # staker 5
    echo "" | $client transfer 10000 from mathias_test1 to staker5 --burn-cap 0.257

    # Delegate to delegate1
    echo "" | $client set delegate for staker1 to delegate1
    echo "" | $client set delegate for staker2 to delegate1

    # Delegate to delegate2
    echo "" | $client set delegate for staker3 to delegate2
    echo "" | $client set delegate for staker4 to delegate2
    echo "" | $client set delegate for staker5 to delegate2

    # let's wait few cycles for parameters to be taken into account
    dlg2_expected_limit=5000000
    while true; do
        dlg2_limit_of_staking_over_baking=$($client rpc get /chains/main/blocks/head/context/delegates/tz1dLG2tSWJzYXRNEeQQWoYpF5rCB5WF33yT/active_staking_parameters | jq .limit_of_staking_over_baking_millionth)
        if [ "$dlg2_limit_of_staking_over_baking" = "$dlg2_expected_limit" ]; then
            echo "dlg1_limit_of_staking_over_baking is $dlg2_limit_of_staking_over_baking"
            break
        fi
        sleep 60
    done

    # Stake 7000 tez
    stake 7000 staker1
    # Stake 9900 tez
    stake 9900 staker2
    # Stake 1000 tez
    stake 1000 staker3
    # Stake 3000 tez
    stake 3000 staker5
}

function report_day1() {
    echo "Reporting day 1"
}
# Thursday
function day2() {

    echo "Running the tests for day 2 of the week"
    wallet_dir=~/octez_teztnets_wallet_"$weeklynet"

    client="./octez-client -d $wallet_dir"
    # unstake 5000 tez after 2 days for staker1
    echo "" | $client unstake 5000 for staker1
    # Stake 1000 tez more for staker3
    stake 1000 staker3
    # Unstake all for staker5
    echo "" | $client unstake 4000 for staker5
    # Stake 3000 tez directly after unstaking
    stake 3000 staker5
    # Change delegate to delegate1 directly after staking
    echo "" | $client set delegate for staker5 to delegate1
}

function double_bake_commands() {
    echo "to double bake, please run the following functions in separate terminals" #delegate 2 double bakes!
    printf "In terminal 1: \033[0;32mstart the secondary node.\033[0m\n"
    echo "> $0 -w $weeklynet -t"
    printf "In terminal 2: \033[0;32mstart the secondary baker\033[0m\n"
    echo "> $0 -w $weeklynet -B"
    printf "in terminal 3:  \033[0;32mstart the third node\033[0m\n"
    echo "> $0 -w $weeklynet -N"
    printf "In terminal 4:  \033[0;32mstart the accuser on the third node\033[0m\n"
    echo "> $0 -w $weeklynet -a"
    printf "\033[0;32mConnect the secondary node to the third node\033[0m\n"
    echo "> $0 -w $weeklynet -c"
}

# Friday
function day3() {

    echo "Running the tests for day 3 of the week"
    wallet_dir=~/octez_teztnets_wallet_"$weeklynet"

    client="./octez-client -d $wallet_dir"
    # Change delegate to delegate2 after 3 days for staker1
    echo "" | $client set delegate for staker1 to delegate2
    # Stake 1000 tez more for staker3
    stake 1000 staker3
    # Unstake 4000 tez for staker5
    echo "" | $client unstake 4000 for staker5

    # delegate 1 updates staking factor to 5 and reduce edge to 0.5 and stakes 3000 more tez
    $client set delegate parameters for delegate1 --edge-of-baking-over-staking 0.5 --limit-of-staking-over-baking 5
    stake 3000 delegate1

    double_bake_commands
}

# Saturday
function day4() {

    echo "Running the tests for day 4 of the week"
    wallet_dir=~/octez_teztnets_wallet_"$weeklynet"

    client="./octez-client -d $wallet_dir"
    # Stake 5000 tez for staker1
    stake 5000 delegate1
    # Unstake all for staker2
    echo "" | $client unstake 100000 for staker2
    # Stake 1000 tez for staker3
    stake 1000 staker3
    # Transfer 1000 tez to staker1
    echo "" | $client transfer 1000 from staker5 to staker1
    # Transfer 1000 tez to staker2
    echo "" | $client transfer 1000 from staker5 to staker2
    # Transfer 1000 tez to staker3
    echo "" | $client transfer 1000 from staker5 to staker3
    # Transfer 1000 tez to staker4
    echo "" | $client transfer 1000 from staker5 to staker4

    # Stake all for delegate1
    full_balance=$($client rpc get /chains/main/blocks/head/context/delegates/tz1dLg1FCT9HahvrfjsjyRdg3io5BjuRHCYk/full_balance | tr -d '"')
    frozen_deposits=$($client rpc get /chains/main/blocks/head/context/delegates/tz1dLg1FCT9HahvrfjsjyRdg3io5BjuRHCYk/current_frozen_deposits | tr -d '"')
    to_stake=$((full_balance - frozen_deposits))
    to_stake_utez_to_tez=$((to_stake / 1000000))
    #echo stake all but 1 tez with delegate1
    stake $((to_stake_utez_to_tez - 1)) delegate1
}

# Sunday
function day5() {

    echo "Running the tests for day 5 of the week"
    wallet_dir=~/octez_teztnets_wallet_"$weeklynet"

    client="./octez-client -d $wallet_dir"
    # Stake 1000 tez for staker3
    echo "" | $client unstake 1000 for staker3

}

# Monday
function day6() {

    echo "Running the tests for day 6 of the week"
    wallet_dir=~/octez_teztnets_wallet_"$weeklynet"

    client="./octez-client -d $wallet_dir"
    # Unstake all for staker1
    echo "" | $client unstake 10000 for staker1
    # Stake 1000 tez for staker3
    echo "" | $client unstake 1000 for staker3
}

# Tuesday
function day7() {
    echo "Running the tests for day 7 of the week"
    wallet_dir=~/octez_teztnets_wallet_"$weeklynet"

    client="./octez-client -d $wallet_dir"
    # Unstake all for staker3
    echo "" | $client unstake 100000 for staker3
}

function report_stake() {
    echo
}

# Stakers persona/scenario
# staker 1:
# initial balance 10000 tez
# delegates to delegate1
# stakes 7000 tez
# unstake 5000 tez after 2 days
# change delegate to delegate2 after 3 days
# stakes 5000 tez after 4 days
# unstake all after 6 days

# staker 2:
# intial balance 10000 tez
# delegates to delegate1
# stakes 10000 tez
# unstake all after 4 days

# staker 3:
# initial balance 10000 tez
# delegates to delegate2
# stakes 1000 tez
# stakes 1000 tez more after 2 days
# stakes 1000 tez more after 3 days
# stakes 1000 tez more after 4 days
# stakes 1000 tez more after 5 days
# stakes 1000 tez more after 6 days
# unstake all after 7 days

# staker 4:
# initial balance 10000 tez
# delegates to delegate2

# staker 5:
# initial balance 10000 tez
# delegates to delegate2
# stakes 3000 tez
# unstake all after 2 days
# stakes 3000 tez directly after unstaking
# change delegate to delegate1 directly after staking
# unstake 4000 tez after 3 days
# transfer 1000 tez to staker 1 after 4 days
# transfer 1000 tez to staker 2 directly after transfering to staker 1
# transfer 1000 tez to staker 3 directly after transfering to staker 2
# transfer 1000 tez to staker 4 directly after transfering to staker 3

# Delegates persona/scenario

# delegate 1:
# initial balance 400_000 tez
# delegates, initialy stakes only 100_000 tez
# limits staking  factor to 0.1
# edge of baking over staking = 1
# day 1 updates staking factor to 2
# day 3 updates staking factor to 5 and reduce edge to 0.5 and stakes 3000 more tez
# day 4 stakes all

# delegate 2:
# initial balance 400_000 tez
# stakes all from the start
# limits staking factor to 5
# edge of baking over staking = 0.1
# launches a second baker after 3 days
# stops second baker after 4 days

# Run the tests for day n of the week
function run() {
    day=$1

    echo "Running the tests for day $day of the week"
    case $day in
    1)
        day1
        ;;
    2)
        day2
        ;;
    3)
        day3
        ;;
    4)
        day4
        ;;
    5)
        day5
        ;;
    6)
        day6
        ;;
    7)
        day7
        ;;
    *)
        echo "Invalid day of the week"
        exit 1
        ;;
    esac

    # Run the tests
}

# Print report for day n of the week
function report() {
    day=$1

    echo "Printing report for day $day of the week"
    # Print the report
}

while getopts ":hznuDtBNacbd:w:r:" opt; do
    case $opt in
    h)
        help
        exit 0
        ;;
    u)
        report_unstake delegate1
        ;;
    D)
        double_bake_commands
        ;;
    a)
        start_third_node_accuser
        ;;
    w)
        weeklynet=$OPTARG
        ;;
    n)
        init_node
        ;;
    b)
        init_baker
        ;;
    B)
        double_baker_baker
        ;;
    N)
        start_third_node
        ;;
    c)
        connect_secondary_to_third_node
        ;;
    d)
        run $OPTARG
        ;;
    r)
        report $OPTARG
        ;;
    t)
        double_bake_node
        ;;
    z)
        stakers_report
        ;;
    \?)
        echo "Invalid option: -$OPTARG" >&2
        help
        exit 1
        ;;
    \*)
        help
        exit 1
        ;;
    :)
        printf "missing argument for -%s\n" "$OPTARG" >&2
        help
        exit 1
        ;;

    esac
done
if [ $OPTIND -eq 1 ]; then
    echo "No options were passed"
    help
    exit 1
fi
