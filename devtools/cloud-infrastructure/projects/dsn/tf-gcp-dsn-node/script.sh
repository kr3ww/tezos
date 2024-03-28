#terraform apply

terraform output -json | jq -r '."dsn-ips" | del(.type[0]) | .value ' | tee mapping.json
ips=$(terraform output -json | jq -r '."dsn-ips" | del(.type[0]) | .value | to_entries[] | .value.external_ip' | paste -d ","  - - - - - - -)

echo $ips

jq -c '.[]' mapping.json | while read i; do
    name=$(echo $i | jq -r ' .name') 
    zone=$(echo $i | jq -r ' .zone')
    gcloud compute ssh --zone "$zone" "$name" --project "dsn-benchmark" --  -n -q -t -t "sudo docker ps -aq | xargs -r sudo docker rm -f && exit"
done



counter=0
jq -c '.[]' mapping.json | while read i; do
    # do stuff with $i
    name=$(echo $i | jq -r ' .name') 
    zone=$(echo $i | jq -r ' .zone')
    ip=$(echo $i | jq -r ' .external_ip') 
    echo "$name $zone $ip"
    if [[ $counter -eq 0 ]] then
	    gcloud compute ssh --zone "$zone" "$name" --project "dsn-benchmark" --  -n -q -t -t "gcloud auth print-access-token | sudo docker login -u oauth2accesstoken --password-stdin https://europe-docker.pkg.dev && sudo docker pull europe-docker.pkg.dev/dsn-benchmark/dsn-registry/sequencer:latest && sudo docker run --cpus="4" --entrypoint '/bin/sh' -p 64001:9949  -dti europe-docker.pkg.dev/dsn-benchmark/dsn-registry/sequencer:latest -c 'sequencer $ips' && exit"
    else
	    c=$(($counter+1))
	    gcloud compute ssh --zone "$zone" "$name" --project "dsn-benchmark" --  -n -q -t -t "gcloud auth print-access-token | sudo docker login -u oauth2accesstoken --password-stdin https://europe-docker.pkg.dev && sudo docker pull europe-docker.pkg.dev/dsn-benchmark/dsn-registry/sequencer:latest && sudo docker run --cpus="4" --entrypoint '/bin/sh' -p 64001:64001  -dti europe-docker.pkg.dev/dsn-benchmark/dsn-registry/sequencer:latest -c 'key_holder --index $c $ips' && exit"
    fi
    counter=$((counter+1))
done

#gcloud compute ssh --zone "us-west1-b" "dsn-node-us-west1-julien-threshold" --project "dsn-benchmark"

# run sequencer for first node, then key holder
# extract ip from mapping for sequencer, then keep the rest for key holders

#for each 
#gcloud auth print-access-token | sudo docker login -u oauth2accesstoken --password-stdin https://europe-docker.pkg.dev

# sudo docker pull europe-docker.pkg.dev/dsn-benchmark/dsn-registry/sequencer
#sudo docker run --entrypoint '/bin/sh' -p 64000:9949  -t europe-docker.pkg.dev/dsn-benchmark/dsn-registry/sequencer:latest   -c "sequencer"


###sudo docker run -p 64000:9949 -t europe-docker.pkg.dev/dsn-benchmark/dsn-registry/sequencer:latest


