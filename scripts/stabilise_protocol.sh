#!/usr/bin/env bash

set -e

## The script may create commits. Keep track of the number of commits to clean up in case of an error
commits=0

## Log colors:
yellow="\e[33m"
red="\e[31m"
blue="\e[34m"
green="\e[32m"
cyan="\e[36m"
reset="\e[0m"

function error() {
    if [ -t 1 ]; then
        echo -e "${red}Error: $*${reset}" 1>&2
    else
        echo "Error: $*" 1>&2
    fi
}

function warning() {
    if [ -t 1 ]; then
        echo -e "${yellow}Warning: $*${reset}" 1>&2
    else
        echo "Warning: $*" 1>&2
    fi
}

function log_blue() {
    if [ -t 1 ]; then
        echo -e "${blue}$*${reset}"
    else
        echo "$*"
    fi
}

function log_green() {
    if [ -t 1 ]; then
        echo -e "${green}$*${reset}"
    else
        echo "$*"
    fi
}

function log_cyan() {
    if [ -t 1 ]; then
        echo -e "${cyan}$*${reset}"
    else
        echo "$*"
    fi
}

function clean_and_exit() {
    if [ $# -ne 2 ]; then
        echo "Cleaning up because of an error at $0"
    else
        echo "Cleaning up because of an error at $0:$1"
    fi
    if [ "$commits" -gt 0 ]; then
        echo "Cleaning up"
        git reset --hard HEAD~$commits
    fi

    warning "Cleaning up created files"
    echo "rm -rf src/proto_${protocol_target}"
    rm -rf src/proto_${protocol_target}
    echo "rm -rf docs/${label}"
    rm -rf docs/${label}
    echo "rm -rf src/proto_${version}_${short_hash}"
    rm -rf src/proto_${version}_${short_hash}
    echo "rm -rf src/proto_${version}"
    rm -rf src/proto_${version}
    echo "exiting..."
    exit 1
}

## Automatically clean and exit on error
trap clean_and_exit ERR

usage="Usage:

$ ./scripts/snapshot.sh command [<args>] [global options]
usual commands are:


-s -f <protocol_source> -t <protocol_target>
stabilises an existing experimental protocol into a
frozen one and link it into the CI to start its
stabilisation period

-p -f <protocol_source> -t <snapshot_protocol>
snapshots a stable protocol into an injectable one
where <snapshot_protocol> should be a lower case
alphabetic word followed by a 3-digit number.
e.g. 'stockholm_022'

-u -f <protocol_source>
prepares a protocol to be used in a user-activated
upgrade.

-o -f <protocol_source>
prepares a protocol to be used in a user-activated
protocol override.

Global options:
-h
prints this help message.

-l
links the created protocol in the node, client and codec.

-g
creates git commits for each step of the process.
"
# Read command line arguments
while getopts "glhspuof:t:" opt; do
    case ${opt} in
    h)
        echo "$usage"
        exit 0
        ;;
    l)
        link=true
        ;;
    g)
        git=true
        ;;
    s)
        command="stabilise"
        ;;
    p)
        command="snapshot"
        ;;
    u)
        command="user_activated_upgrade"
        ;;
    o)
        command="user_activated_protocol_override"
        ;;
    f)
        protocol_source=$OPTARG
        ;;
    t)
        protocol_target=$OPTARG
        ;;
    \?)
        error "Invalid option: $OPTARG" 1>&2
        echo "$usage" 1>&2
        clean_and_exit 1 $LINENO
        ;;
    :)
        error "Invalid option: $OPTARG requires an argument" 1>&2
        echo "$usage" 1>&2
        clean_and_exit 1 $LINENO
        ;;
    esac
done

# Check if commands are valid
# if command =  stabilise then protocol_source and protocol_target are required
# if command =  snapshot then protocol_source and protocol_target are required
# if command =  upgrade then protocol_source is required
# if command =  override then protocol_source is required
if [ -z "$command" ]; then
    echo "No command specified" 1>&2
    echo "$usage" 1>&2
    clean_and_exit 1 $LINENO
fi
if [ "$command" = "stabilise" ] || [ "$command" = "snapshot" ]; then
    if [ -z "$protocol_target" ]; then
        error "No protocol target specified" 1>&2
        echo "$usage" 1>&2
        clean_and_exit 1 $LINENO
    fi
    if [ -z "$protocol_source" ]; then
        error "No protocol source specified" 1>&2
        echo "$usage" 1>&2
        clean_and_exit 1 $LINENO
    fi
    if [ "$protocol_source" = "$protocol_target" ]; then
        error "Protocol source and target should be different" 1>&2
        echo "$usage" 1>&2
        clean_and_exit 1 $LINENO
    fi
    #
    msg="Will $command protocol from 'src/proto_$protocol_source' into  'src/proto_$protocol_target'"

fi

if [ "$command" = "user_activated_upgrade" ] || [ "$command" = "user_activated_protocol_override" ]; then
    if [ -z "$protocol_source" ]; then
        error "No protocol source specified" 1>&2
        echo "$usage" 1>&2
        clean_and_exit 1 $LINENO
    fi
    msg="Will prepare 'src/proto_$protocol_source' for $command"
fi

if [ -z "$link" ]; then
    link=false
else
    msg="$msg and link protocol $protocol_target in the node, client and codec"
fi

# echo msg in yellow
log_blue "${msg}."

# Check if the protocol source exists
if [ ! -d "src/proto_${protocol_source}" ]; then
    error "the directory 'src/proto_${protocol_source}' does not exist" 1>&2
    clean_and_exit 1 $LINENO
fi

# if stabilise command is used, protocol_target should be of the form [a-z]+[0-9]*
if [ "$command" = "stabilise" ]; then
    if ! [[ "$protocol_target" =~ ^[a-z]+[0-9]*$ ]]; then
        error "protocol_target should be of the form [a-z]+[0-9]+" 1>&2
        clean_and_exit 1 $LINENO
    fi
fi

# if snapshot_command is used, protocol_target should be of the form [a-z]+_[0-9][0-9][0-9]
if [ "$command" = "snapshot" ]; then
    if ! [[ "$protocol_target" =~ ^[a-z]+_[0-9][0-9][0-9]$ ]]; then
        error "protocol_target should be of the form [a-z]+_[0-9][0-9][0-9]" 1>&2
        clean_and_exit 1 $LINENO
    fi
fi

script_dir="$(cd "$(dirname "$0")" && pwd -P)"
cd "$script_dir"/..

function snapshot_protocol() {
    capitalized_label=$(tr '[:lower:]' '[:upper:]' <<<"${label:0:1}")${label:1}

    capitalized_source=$(tr '[:lower:]' '[:upper:]' <<<"${protocol_source:0:1}")${protocol_source:1}

    #replace _ with - inn protocol_source
    tezos_protocol_source=$(echo "$protocol_source" | tr '_' '-')

    # e.g. Pt8PY9P47nYw7WgPqpr49JZX5iU511ZJ9UPrBKu1CuYtBsLy7q7 (set below)
    long_hash=
    # e.g. Pt8PY9P4 (set below)
    short_hash=

    if ! [ -d "src/proto_${protocol_source}" ]; then
        error "'src/proto_${protocol_source}' does not exist" 1>&2
        clean_and_exit 1 $LINENO
    fi

    if ! [ -d "docs/${protocol_source}" ]; then
        error "'docs/${protocol_source}' does not exist" 1>&2
        clean_and_exit 1 $LINENO
    fi

    if [ -d "src/proto_${version}" ]; then
        error "'src/proto_${version}' already exists, you should remove it."
        clean_and_exit 1 $LINENO
    fi

    if [ -d "docs/${label}" ]; then
        error "'docs/${label}' already exists, you should remove it."
        clean_and_exit 1 $LINENO
    fi

    # create a temporary directory until the hash is known
    # this is equivalent to `cp src/proto_alpha/ src/proto_${version}` but only for versioned files
    echo "Copying src/proto_${protocol_source} to src/proto_${version}"
    mkdir /tmp/tezos_proto_snapshot
    git archive HEAD "src/proto_${protocol_source}/" | tar -x -C /tmp/tezos_proto_snapshot
    mv "/tmp/tezos_proto_snapshot/src/proto_${protocol_source}" "src/proto_${version}"
    rm -rf /tmp/tezos_proto_snapshot

    if [ "${git}" ]; then
        git add "src/proto_${version}"
        git commit -m "Protocol ${version} ${command}: copy from $protocol_source"
        log_cyan "Created commit: copy from $protocol_source"
        commits=$((commits + 1))
    fi

    echo "Copying docs/$protocol_source to docs/${label}"
    mkdir /tmp/tezos_proto_doc_snapshot
    git archive HEAD docs/${protocol_source}/ | tar -x -C /tmp/tezos_proto_doc_snapshot
    mv "/tmp/tezos_proto_doc_snapshot/docs/${protocol_source}" "docs/${label}"
    rm -rf /tmp/tezos_proto_doc_snapshot

    if [ "${git}" ]; then
        git add "docs/${label}"
        git commit -m "Protocol ${version} ${command}: copy docs from docs/$protocol_source"
        log_cyan "Created commit: copy docs from docs/$protocol_source"
        commits=$((commits + 1))
    fi

    # set current version
    # Starting from 018 the version value moved to `constants_repr`. To be
    # able to snapshot older protocol the `raw_context` file is kept even
    # if it is not strictly needed anymore.
    echo "Setting current version in raw_context and proxy"
    if [ "${label}" = "${version}" ]; then

        sed -i.old.old -e "s/let version_value = \"${protocol_source}_current\"/let version_value = \"${protocol_target}\"/" \
            "src/proto_${version}/lib_protocol/constants_repr.ml" \
            "src/proto_${version}/lib_protocol/raw_context.ml" \
            "src/proto_${version}/lib_client/proxy.ml"
    else
        sed -i.old.old -e "s/let version_value = \"${protocol_source}\"/let version_value = \"${protocol_target}\"/" \
            "src/proto_${version}/lib_protocol/constants_repr.ml" \
            "src/proto_${version}/lib_protocol/raw_context.ml" \
            "src/proto_${version}/lib_client/proxy.ml"
    fi

    if [ "${git}" ]; then
        git add "src/proto_${version}/lib_protocol/constants_repr.ml" \
            "src/proto_${version}/lib_protocol/raw_context.ml" \
            "src/proto_${version}/lib_client/proxy.ml"
        git commit -m "Protocol ${version} ${command}/proto_${version}: set current version"
        log_cyan "Created commit: set current version"
        commits=$((commits + 1))
    fi

    log_cyan "Computing hash"
    long_hash=$(./octez-protocol-compiler -hash-only "src/proto_${version}/lib_protocol")
    short_hash=$(echo "$long_hash" | head -c 8)
    log_cyan "Hash computed: $long_hash"

    # move directory to the new name if not in stabilisation
    if ! [ "${version}" = "${label}" ]; then
        new_protocol_name="${version}_${short_hash}"
        new_tezos_protocol="${version}-${short_hash}"
        new_versioned_name="${version}_${label}"

        if [ -d "src/proto_${new_protocol_name}" ]; then
            error "'src/proto_${new_protocol_name}' already exists, you should remove it"
            clean_and_exit 1 $LINENO
        fi

        mv "src/proto_${version}" "src/proto_${new_protocol_name}"

        if [ "${git}" ]; then
            git add "src/proto_${new_protocol_name}"
            git rm -r "src/proto_${version}"
            git commit -m "Protocol ${version} ${command}: rename to proto_${new_protocol_name}"
            log_cyan "Created commit: rename to proto_${new_protocol_name}"
            commits=$((commits + 1))
        fi
    else
        new_protocol_name="${version}"
        new_tezos_protocol="${version}"
        new_versioned_name="${label}"
    fi

    # fix versioned links (in labels, references, and paths) in docs
    echo "Fixing versioned links in docs"
    cd "docs/${label}"
    find . -name \*.rst -exec \
        sed -i.old \
        -e "s,src/proto_${protocol_source},src/proto_${new_protocol_name},g" \
        -e "s,tezos-protocol-${tezos_protocol_source}/,tezos-protocol-${new_tezos_protocol}/,g" \
        -e "s,raw_protocol_${protocol_source}/,raw_protocol_${new_protocol_name}/,g" \
        -e "s/_${protocol_source}:/_${label}:/g" \
        -e "s/_${protocol_source}>/_${label}>/g" \
        -e "s/_${protocol_source}\`/_${label}\`/g" \
        -e "s/-${protocol_source}.html/-${label}.html/g" \
        \{\} \;

    if [ "${git}" ]; then
        git add .
        git commit -m "Protocol ${version} ${command}/docs/${label}: fix versioned links in docs"
        log_cyan "Created commit: fix versioned links in docs"
        commits=$((commits + 1))
    fi

    cd ../..

    # generate docs/protocols/042_jeanmichel.rst from docs/protocols/alpha.rst
    echo "Copying+fixing docs/protocols/${protocol_source}.rst to docs/protocols/${new_versioned_name}.rst"
    sed -e "s/^Protocol ${capitalized_source}/Protocol ${capitalized_label}/" \
        -e "s/protocol ${capitalized_source}/protocol ${capitalized_label}/" \
        -e "s,src/proto_${protocol_source},src/proto_${new_protocol_name},g" \
        "docs/protocols/${protocol_source}.rst" >"docs/protocols/${new_protocol_name}.rst"

    if [ "${git}" ]; then
        git add "docs/protocols/${new_protocol_name}.rst"
        git commit -m "Protocol ${version} ${command}/docs/protocols/${new_protocol_name}.rst: copy and fix"
        log_cyan "Created commit: copy and fix docs/protocols/${new_protocol_name}.rst"
        commits=$((commits + 1))
    fi

    # add entries in the doc index for the snaptshotted protocol by
    # pattern-matching some existing lines and inserting variations thereof
    echo "Add entries in the doc index"
    doc_index="docs/index.rst"

    if [ "${label}" = "${version}" ]; then

        awk -v PATTERN1="${capitalized_source} Dev Protocol Reference <${protocol_source}/index>" \
            -v REPLACEMENT1="${capitalized_label} Protocol Reference <${label}/index>" \
            -v PATTERN2='protocols/${protocol_source}' \
            -v REPLACEMENT2="protocols/${new_versioned_name}" '{
        if ($0 ~ PATTERN1) {
            x=$0
            sub(PATTERN1,REPLACEMENT1)
            print
            print x
        } else if ($0 ~ PATTERN2) {
            x=$0
            sub(PATTERN2,REPLACEMENT2)
            print
            print x
        } else {
          print
        }
     }' <"${doc_index}" >"${doc_index}.tmp"
        mv "${doc_index}.tmp" "$doc_index"
    else
        # we are snapshotting, simply replace all occurences of ${protocol_source} with ${label} in the index
        sed -i.old -e "s/${protocol_source}/${label}/g" "$doc_index"
    fi

    if [ "${git}" ]; then
        git add "$doc_index"
        git commit -m "Protocol ${version} ${command}/$doc_index: add entries"
        log_cyan "Created commit: add entries in the doc index"
        commits=$((commits + 1))
    fi

    # Replace test invocation headers that mention protocol_source
    find "src/proto_${new_protocol_name}" -type f -path \*/test/\*.ml \
        -exec sed -i "s@Invocation:\(.*\)/proto_${protocol_source}/\(.*\)@Invocation:\1/proto_${new_protocol_name}/\2@" \{\} \;

    if [ "${git}" ]; then
        git add "src/proto_${new_protocol_name}"
        git commit -m "Protocol ${version} ${command}/src/proto_${new_protocol_name}: fix test invocation headers"
        log_cyan "Created commit: fix test invocation headers"
        commits=$((commits + 1))
    fi

    cd "src/proto_${new_protocol_name}"
    # rename main_*.ml{,i} files of the binaries
    find . -name main_\*_"${protocol_source}".ml -or -name main_\*_"${protocol_source}".mli | while read -r file; do
        new_file=${file//_"${protocol_source}"/_"${new_protocol_name}"}
        if [ "${git}" ]; then
            git mv "$file" "$new_file"
        else
            mv "$file" "$new_file"
        fi
    done

    if [ "${git}" ]; then
        git commit --allow-empty -m "Protocol ${version} ${command}/src/proto_${new_protocol_name}: rename main_*.ml{,i} files"
        log_cyan "Created commit: rename main_*.ml{,i} files"
        commits=$((commits + 1))
    fi

    cd lib_protocol

    # replace fake hash with real hash, this file doesn't influence the hash
    sed -i.old -e 's/"hash": "[^"]*",/"hash": "'"$long_hash"'",/' \
        TEZOS_PROTOCOL

    if [ "${git}" ]; then
        git add TEZOS_PROTOCOL
        git commit -m "Protocol ${version} ${command}/src/proto_${new_protocol_name}/lib_protocol/TEZOS_PROTOCOL: replace fake hash with real hash"
        log_cyan "Created commit: replace fake hash with real hash"
        commits=$((commits + 1))
    fi

    # We use `--print0` and `xargs -0` instead of just passing the result
    # of find to sed in order to support spaces in filenames.
    find . -type f -print0 | xargs -0 \
        sed -i.old -e "s/protocol_${protocol_source}/protocol_${new_protocol_name}/" \
        -e "s/protocol-${tezos_protocol_source}/protocol-${new_tezos_protocol}/" \
        -e "s/protocol-functor-${tezos-protocol-source}/protocol-functor-${new_tezos_protocol}/"
    # add this protocol to the immutable list
    printf %s "$long_hash" >>../../lib_protocol_compiler/final_protocol_versions

    if [ "${git}" ]; then
        git add .
        git add ../../lib_protocol_compiler/final_protocol_versions
        git commit -m "Protocol ${version} ${command}/src/proto_${new_protocol_name}/lib_protocol: replace fake hash with real hash"
        log_cyan "Created commit: replace fake hash with real hash"
        commits=$((commits + 1))
    fi

    cd ../../..

    # remove files generated by sed
    find . -name '*.old' -exec rm {} \;

    # automatically add the new protocol tag to alcotezt

    temp_file=$(mktemp)
    tac tezt/lib_alcotezt/alcotezt_utils.ml | tail +2 | tac >"$temp_file"
    echo "  | Some \"${new_protocol_name}\" -> [\"${label}\"]" >>"$temp_file"
    echo "  | Some _ -> assert false" >>"$temp_file"
    mv "$temp_file" tezt/lib_alcotezt/alcotezt_utils.ml

    if [ "${git}" ]; then
        git add tezt/lib_alcotezt/alcotezt_utils.ml
        git commit -m "Protocol ${version} ${command}/tezt/lib_alcotezt/alcotezt_utils.ml: add new protocol tag"
        log_cyan "Created commit: add new protocol tag to alcotezt"
        commits=$((commits + 1))
    fi

    cd "$script_dir"/..

    log_blue "add octez-activate-${label} command to client sandbox"
    if [ "${label}" = "${version}" ]; then

        sed "/parameters_file=\"\$bin_dir.*/i \    ${label}_parameters_file=\"\$bin_dir/../../_build/default/src/proto_${label}/lib_parameters/sandbox-parameters.json\"" -i src/bin_client/octez-init-sandboxed-client.sh
        sed "/alias octez-activate-${protocol_source}=.*/i \alias octez-activate-${label}=\"\$client -block genesis activate protocol $long_hash with fitness 1 and key activator and parameters $\${label}_parameters_file\";" -i src/bin_client/octez-init-sandboxed-client.sh

    else
        sed -i.old -e "s@${protocol_source}_parameters_file=\"\$bin_dir.*@${label}_parameters_file=\"\$bin_dir/../../_build/default/src/proto_${new_protocol_name}/lib_parameters/sandbox-parameters.json\"@" \
            -e "s/alias octez-activate-${protocol_source}=.*/alias octez-activate-${label}=\"\$client -block genesis activate protocol ${long_hash} with fitness 1 and key activator and parameters \$${label}_parameters_file\";/" \
            src/bin_client/octez-init-sandboxed-client.sh

    fi
    if [ "${git}" ]; then
        git add src/bin_client/octez-init-sandboxed-client.sh
        git commit -m "Protocol ${version} ${command}/src/bin_client/octez-init-sandboxed-client.sh: add octez-activate-beta command to client sandbox"
        log_cyan "Created commit: add octez-activate-beta command to client sandbox"
        commits=$((commits + 1))
    fi

}

#run command
case $command in
stabilise)
    label=$protocol_target
    version=$protocol_target
    snapshot_protocol "$protocol_source" "$protocol_target"
    sed -i "s/${protocol_source}/${label}/g" "src/proto_${label}/README.md"
    if [ "${git}" ]; then
        git add .
        git commit -m "Protocol ${label} stabilisation: rename protocol in the README and docs"
        log_cyan "Created commit: rename protocol in the README and docs"
        commits=$((commits + 1))
    fi
    if [ "$link" = true ]; then
        echo -e "\e[33mLinking protocol in the node, client and codec\e[0m"
        echo "link_protocol.sh src/proto_${label}"
        sed "/let *${protocol_source} = active Name.${protocol_source}/i \  let _${protocol_target} = active Name.${protocol_target}\n" -i manifest/product_octez.ml
        ocamlformat -i manifest/product_octez.ml
        if [ "${git}" ]; then
            git add .
            git commit -m "Protocol ${label} stabilisation: link protocol in the node, client and codec"
            log_cyan "Created commit: link protocol in the node, client and codec"
            commits=$((commits + 1))
        fi
        # make manifest
        log_blue "Make manifest"
        make -C manifest
        if [ "${git}" ]; then
            git add .
            git commit -m "Protocol ${version} ${command}/manifest: make manifest"
            log_cyan "Created commit: make manifest"
            commits=$((commits + 1))
        fi
    fi

    if [ "${git}" ]; then
        echo "$commits commits created"
        echo "You can review them and squash them if needed"
        echo you want to remove them you can run
        echo "git reset --hard HEAD~$commits"
    fi
    ;;
snapshot)
    # e.g. stockholm
    label=$(echo "$protocol_target" | cut -d'_' -f1)
    # e.g. 022
    version=$(echo "$protocol_target" | cut -d'_' -f2)
    if ! { [[ "$label" =~ ^[a-z]+$ ]] && [[ "$version" =~ ^[0-9][0-9][0-9]$ ]]; }; then
        error "Wrong protocol version."
        error "Name should be a lowercase alphabetic word."
        error "Number should be a 3-digit number."
        echo
        echo "$usage"
        clean_and_exit 1 $LINENO
    fi
    snapshot_protocol "$protocol_source" "$protocol_target"
    # remove the README because it is specific to Experimental/Stabilised protocols
    rm "src/proto_${version}_${short_hash}/README.md"
    if [ "${git}" ]; then
        git add .
        git commit -m "Protocol ${label} snapshot: remove README"
        log_cyan "Created commit: remove README"
        commits=$((commits + 1))
    fi
    if [ "$link" = true ]; then
        log_blue "Linking protocol in the node, client and codec"
        echo "link_protocol.sh src/proto_${version}_${short_hash}"
        sed "/let _${protocol_source} = active .*/i \  let _${version}_${short_hash} = active (Name.v \"${short_hash}\" ${version})\n" -i manifest/product_octez.ml
        if [ "${git}" ]; then
            git add .
            git commit -m "Protocol ${label} stabilisation: link protocol in the node, client and codec"
            log_cyan "Created commit: link protocol in the node, client and codec"
            commits=$((commits + 1))
        fi
        # make manifest
        log_blue "Make manifest"
        make -C manifest
        if [ "${git}" ]; then
            git add .
            git commit -m "Protocol ${version} ${command}/manifest: make manifest"
            log_cyan "Created commit: make manifest"
            commits=$((commits + 1))
        fi
    fi
    if [ "${git}" ]; then
        echo "$commits commits created"
        echo "You can review them and squash them if needed"
        echo "If you want to remove them you can run"
        echo "git reset --hard HEAD~$commits"
    fi
    ;;
user_activated_upgrade)
    user_activated_upgrade "$protocol_source"
    ;;
user_activated_protocol_override)
    user_activated_protocol_override "$protocol_source"
    ;;
esac
