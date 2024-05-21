#!/bin/sh

SCRIPT_DIR="$(dirname "$(realpath "$0")")"
ENV_DIR=${ENV_DIR:-$SCRIPT_DIR/../../envs}
ENV_DIR=$(realpath $ENV_DIR)
NETWORK=${NETWORK:-ghostnet}
NETWORK=$(echo "$NETWORK" | tr '[:upper:]' '[:lower:]')
TEMPLATE_FILE=$(realpath "$SCRIPT_DIR/../../config/dev_template.yaml")
OUTPUT_FILE=$1

TEZOS_CLIENT_DIR=$(realpath ${TEZOS_CLIENT_DIR:-"$SCRIPT_DIR/../../.tezos-client"})

endpoint="https://rpc.tzkt.io/$NETWORK"

. ${ENV_DIR}/etherlink-${NETWORK}.env
. ${ENV_DIR}/accounts.env


string_to_hex() {
    local input_string="$1"
    local hex_output=""
    local i=0
    local char

    while [ $i -lt ${#input_string} ]; do
        char=${input_string:$i:1}
        hex_char=$(printf "%02x" "'$char")
        hex_output="${hex_output}${hex_char}"
        i=$((i + 1))
    done

    echo "$hex_output"
}


SEQUENCER_PK=$(octez-client -d "$TEZOS_CLIENT_DIR" --endpoint "$endpoint" show address "sequencer" 2>&1 | grep "Public Key" | grep -oE "edpk.*")

export SEQUENCER_PK=$(string_to_hex "$SEQUENCER_PK")
export EVM_TICKETER=$(string_to_hex "$EVM_TICKETER")

replace_variables() {
    local template="$1"
    # Replace each occurrence of {{VAR}} with the value of the environment variable $VAR
    # Use sed to perform the replacement and output the result to stdout
    sed "s/{{\([^}]*\)}}/\${\1}/g" "$template" | envsubst
}

replace_variables "$TEMPLATE_FILE" > "$OUTPUT_FILE"

# Input string with ':' separated hex values starting with '0x'
input="$BOOTSTRAP_ACCOUNTS"

# Output YAML fragment
output_yaml=""

# Split the input string using ':' as delimiter
oldIFS="$IFS"
IFS=':'
set -- $input
IFS="$oldIFS"

# Loop through each element
for hex_value in "$@"; do
    # Remove the '0x' prefix and convert to lowercase
    hex_value_without_prefix=$(echo "$hex_value" | sed 's/^0x//' | tr 'A-F' 'a-f')
    
    # Append to the output YAML
    output_yaml="$output_yaml  - set:\n"
    output_yaml="$output_yaml      value: 0000dc0a0713000c1e0200000000000000000000000000000000000000000000\n"
    output_yaml="$output_yaml      to: /evm/world_state/eth_accounts/${hex_value_without_prefix}/balance\n"
done

# Print the output YAML fragment
echo "$output_yaml" >> "$OUTPUT_FILE"
