Simple scenario

  $ ./cloud.sh cloud simple --localhost 
  cat /home/saroupille/.ssh/mockup-tf.pub
  docker build -f ../../../tezt/lib_cloud/dockerfiles/debian.Dockerfile --build-arg 'SSH_PUBLIC_KEY=ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABAQCf2wR3e7lz9KV7O5dCHYM7rZuu9UeDPDluo5oIfmW+IS++A0qgpoXJvCvv9YZZo7M/RDs39xQ7rmKJAOZUFJlls1LaA+qldP2IWFePVN6/NqW0l4lhDAZMPDWS5K+VdiRUgyormL0jzXbNJdismQGO27X1f6RNODu6vs+JcGns1j1VJ7xBVR8H7hFd3h+ITv1RN7M2SNv3C6RpjbClWKgZTAg12xINxmov9IZvsO6wqSIWZOgZNKSpw/Ek6LXmdy0eCPCYMgL6Hs8A6nGSZZC72d7yGrB9HTD2/+v4HH/7nEQ7QLcMUuUHQgQJE+zFfO4vHsTcITKia8U3dx+xrG19 mockup-key
  ' --build-arg 'ZCASH_PARAMS_PATH=../../../_opam/share/zcash-params' --build-arg 'DAL_TRUSTED_SETUP_PATH=../../../_opam/share/dal-trusted-setup' --build-arg 'BINARIES_DESTINATION_PATH=/tmp/build_c30544_dune/tezt-runners' -t debian:latest .
  docker run --rm --name mockup-001 --network host -p 30000-30049:30000-30049 debian -D -p 30000 -e
  docker run --rm --name mockup-002 --network host -p 30050-30099:30050-30099 debian -D -p 30050 -e
  echo -n check
  echo -n check
  echo -n check
  echo -n check
  echo 'Hello world'
  echo 'Hello world'
  echo 'Hello world'
  echo 'Hello world'
  ssh -S '~/.ssh/sockets/root@localhost-30000' -O exit root@localhost
  ssh -S '~/.ssh/sockets/root@localhost-30000' -O exit root@localhost
  ssh -S '~/.ssh/sockets/root@localhost-30050' -O exit root@localhost
  ssh -S '~/.ssh/sockets/root@localhost-30050' -O exit root@localhost
  docker kill mockup-001
  docker kill mockup-002
