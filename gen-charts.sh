MAX_PRODUCERS_IDX=3

init_dirs (){
    for prod_id in `seq 0 $MAX_PRODUCERS_IDX`; do
        sudo mkdir -p /var/www/html/dal/producer-${prod_id}/
    done
    sudo mkdir -p /var/www/html/dal/consumer/
}

ocaml_major_heap_charts (){

    for prod_id in `seq 0 $MAX_PRODUCERS_IDX`; do
        python3 gen-graph-from-logs.py producer-${prod_id}.log --prefix-name producer-${prod_id}
        sudo cp producer-${prod_id}*size*.* /var/www/html/dal/producer-${prod_id}/
    done

    python3 gen-graph-from-logs.py consumer.log --prefix-name consumer
    sudo cp consumer*size*.* /var/www/html/dal/consumer/
}

stdout_logs (){
    for prod_id in `seq 0 $MAX_PRODUCERS_IDX`; do
        sudo cp producer-${prod_id}.log /var/www/html/dal/producer-${prod_id}/producer-${prod_id}.log.txt
    done
    sudo cp consumer.log /var/www/html/dal/consumer/consumer.log.txt
}

start_stop_publishing_log(){
    sudo cp publishing.log.txt /var/www/html/dal/
}

nodes_pings_charts (){

    for prod_id in `seq 0 $MAX_PRODUCERS_IDX`; do
        sudo python3 ping_charts.py $HOME/.tezos-dal-node-producer-${prod_id}/daily_logs/daily-*.log \
             --ids ids6HAPxq5o9YLSPYtEX3i9fz6BJQX \
             --outdir "/var/www/html/dal/producer-${prod_id}/ping_charts" \
             --expected 45
    done

    sudo python3 ping_charts.py $HOME/.tezos-dal-node-consumer/daily_logs/daily-*.log \
         --ids idqpqNS7twVBPJdLjRCcK9Z8Gk6Qa5,idrX8urMyvqygcp86EFS2G3RMFsLbS,idr4dxrdi12W8DdNyUqedqCPDFuN3J,idqiZW2Z4WHQ7v2zGkhaQnK66kNScu \
         --outdir "/var/www/html/dal/consumer/ping_charts" \
         --expected 45
}
###

init_dirs

while true; do
    start_stop_publishing_log
    stdout_logs

    ocaml_major_heap_charts
    nodes_pings_charts

    echo "Charts & logs updated"

    sleep 300

done
