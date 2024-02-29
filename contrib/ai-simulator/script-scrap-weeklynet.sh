#!/bin/bash

echo "var total_supply_storage = [" > src/total_supply_storage.js
echo "var total_frozen_stake_storage = [" > src/total_frozen_stake_storage.js

uuid1=$(uuidgen)
uuid2=$(uuidgen)

rm -rf "/tmp/ai-sim-supply/"
rm -rf "/tmp/ai-sim-frozen/"

mkdir -p "/tmp/ai-sim-supply"
mkdir -p "/tmp/ai-sim-frozen"

l=$1

for n in $(seq 0 $l); do
    echo -ne "Launching data request for cycle: $n\r"
    blockNumber=$((128 * (1 + n)))

    (curl -s https://rpc.weeklynet-2024-02-28.teztnets.com/chains/main/blocks/$blockNumber/context/total_supply > "/tmp/ai-sim-supply/$n.txt" &)

    (curl -s https://rpc.weeklynet-2024-02-28.teztnets.com/chains/main/blocks/$blockNumber/context/total_frozen_stake > "/tmp/ai-sim-frozen/$n.txt" &)

done

echo
echo -ne "Waiting for data\r"

for n in $(seq 0 $l); do
    until [ -s "/tmp/ai-sim-supply/$n.txt" ]; do
        sleep 0.1
    done
done

for n in $(seq 0 $l); do
    until [ -s "/tmp/ai-sim-frozen/$n.txt" ]; do
        sleep 0.1
    done
done

for n in $(seq 0 $l); do

    supply=$(cat "/tmp/ai-sim-supply/$n.txt")
    frozen=$(cat "/tmp/ai-sim-frozen/$n.txt")

    if [ $n -ne $l ]; then
        echo "$supply," >> src/total_supply_storage.js
        echo "$frozen," >> src/total_frozen_stake_storage.js
    else
        echo "$supply" >> src/total_supply_storage.js
        echo "$frozen" >> src/total_frozen_stake_storage.js
    fi
done

echo "];" >> src/total_supply_storage.js
echo "export {total_supply_storage};" >> src/total_supply_storage.js

echo "];" >> src/total_frozen_stake_storage.js
echo "export {total_frozen_stake_storage};" >> src/total_frozen_stake_storage.js

echo

rm -r "/tmp/ai-sim-supply/"
rm -r "/tmp/ai-sim-frozen/"

echo "Data fetched and stored successfully."
