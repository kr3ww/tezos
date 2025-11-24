#!/bin/bash

curl --ipv4 -v -H 'Content-Type: application/json' --data '"Coucou"' 'http://localhost:10732/slots' &

sleep 1

start=$(date +%s%3N)

for _ in $(seq 1 20); do
  # curl --ipv4 -v -H 'Content-Type: application/json' --data '"Coucou '"$i"'"' 'http://localhost:10732/slots' &
  curl --ipv4 -v -H 'Content-Type: application/json' --data '"Coucou"' 'http://localhost:10732/slots' &
done

wait

end=$(date +%s%3N)
echo "Duration: $((end - start)) ms"
