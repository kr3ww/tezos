#!/bin/sh
#

# Check if the argument is valid (start or stop)
if [ "$1" != "start" ] && [ "$1" != "stop" ]; then
  echo "Usage: $0 {start|stop}"
  exit 1
fi

# Start or stop the agnostic baker and accuser services
if [ "$1" = "start" ]; then
  if grep -q "\-\-dal-node" /etc/default/octez-baker 2> /dev/null; then
    systemctl start octez-dal-node
  fi
  systemctl start "octez-agnostic-baker"
  systemctl start "octez-agnostic-accuser"

elif [ "$1" = "stop" ]; then
  systemctl stop "octez-agnostic-baker" || true
  systemctl disable "octez-agnostic-baker" || true
  systemctl stop "octez-agnostic-accuser" || true
  systemctl disable "octez-agnostic-accuser" || true
  if grep -q "\-\-dal-node" /etc/default/octez-baker 2> /dev/null; then
    systemctl stop octez-dal-node
  fi
fi
