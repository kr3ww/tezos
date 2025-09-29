#!/usr/bin/env bash

mv publishing.log publishing.log.txt
rm -f publishing.log

sleep 600 ## sleep 15 minutes at startup

while true; do

    echo "Start publishing at `date`" >> publishing.log.txt
    ## Start publishing
    ./publish_slot.sh 0 1 &
    ./publish_slot.sh 0 2 &
    ./publish_slot.sh 0 3 &

    ./publish_slot.sh 1 4 &
    ./publish_slot.sh 1 5 &
    ./publish_slot.sh 1 6 &

    ./publish_slot.sh 2 7 &
    ./publish_slot.sh 2 8 &
    ./publish_slot.sh 2 9 &

    ./publish_slot.sh 3 10 &
    ./publish_slot.sh 3 11 &
    ./publish_slot.sh 3 12 &

    sleep 3600 # Continue publishing for one hour

    # After one hour, stop publishing
    pkill -f 'publish_slot.sh'
    sleep 1
    pkill -f 'publish_slot.sh'
    sleep 1
    pkill -f 'publish_slot.sh'

    echo "Stop publishing at `date`" >> publishing.log.txt
    # Wait 1 hour before starting to publish again
    sleep 3600

done
