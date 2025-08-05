#!/bin/bash


start=$1
end=$2
echo "Running benchmarks from block number $start until $end iteration"
for i in $(seq "$start" "$end"); do
  echo "Iteration for block $i in progress..."
  block_number=$i
  echo $block_number >> results.txt  
  $HOME/Documents/tezos/_build/install/default/bin/etherlink-tooling-comparison --data-dir "/home/user/.octez-evm-node" --block-number "$block_number" -q 3 time -clear-columns -ascii | grep "Apply blueprint"| awk '{print $NF}' >> results.txt
  echo "Iteration for block $i done"
done
echo "Benchmarks ran"