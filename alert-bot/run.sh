#!/bin/sh

echo "Starting..."
while true; do
    ../_build/default/alert-bot/main.exe -l 0.0.0.0 -p 8080 --log-dir logs --max-log-file-size 100000000 --max-log-file-count 10 --hello-to U087414QRMJ --log-level debug
    echo "Server stopped."
    sleep 1
    echo "Restarting..."
done
