#!/bin/sh

SHELL="$(printenv SHELL)"

if [ -z "$SHELL" ]; then
  printf "\033[1;33mSHELL environment variable is undefined.\033[0m\n"
  exit 2
fi

if ! command -v forge > /dev/null; then
  if ! command -v foundryup > /dev/null; then
    printf "\033[1;33m\`foundryup' is missing, can we install it using the suggested approach:\033[0m\n"
    printf "\033[1;33m    curl -L https://foundry.paradigm.xyz | bash\033[0m\n"

    printf "Can we proceed? "
    old_settings=$(stty -g)
    stty raw -echo
    REPLY=$(dd bs=1 count=1 2> /dev/null)
    stty "$old_settings"
    echo "$REPLY"

    case "$REPLY" in
    [yY])
      curl -L https://foundry.paradigm.xyz | bash
      exec "${SHELL}" -lc "$0"
      ;;
    *)
      printf "\033[1;33mAborting.\033[0m\n"
      exit 1
      ;;
    esac
  else
    printf "\033[1;33m\`forge' is missing, we will install it using \`foundryup'.\033[0m\n"
    foundryup
    printf "\033[1;33m\`foundry' tools are now installed, but you need to start a new shell to continue\033[0m\n"
  fi
fi
