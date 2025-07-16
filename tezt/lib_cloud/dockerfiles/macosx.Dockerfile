# This image needs to be updated from time to time, as the code evolves.
# FIXME: Can we automatically get one, instead of hardcoding?
FROM us-central1-docker.pkg.dev/nl-gitlab-runner/registry/tezos/tezos/ci/build@sha256:c43fd483c1c80ee1eb9ca5cdf8b9814008e84c58fab13161ef8408ded2941d9c AS step1

FROM step1 AS step2
WORKDIR /build
RUN git init tezos
WORKDIR /build/tezos
RUN git remote add origin https://gitlab.com/tezos/tezos.git
# This commit was hardcoded. It is supposed to be a recent commit, if the user
# encounters errors, because of incompatibilities between current master and 
# given commit, please change the commit locally to something more recent.
# FIXME: Can we get the latest commit instead?
RUN git fetch --depth 1 origin 808dab60c2de17913084a271d896778dc49e97fa
RUN git checkout 808dab60c2de17913084a271d896778dc49e97fa
RUN ./scripts/slim-mode.sh on
RUN eval $(opam env) && make octez-node

# This step might not be necessary for some environments, depending on docker.
# Overall, it should speed things up for local changes to octez.
FROM step2

ARG COMMIT
RUN git fetch --depth 1 origin $COMMIT
RUN git checkout $COMMIT
RUN eval $(opam env) && make octez-node octez-dal-node octez-client octez-baker


USER root
# SSH key that will be used for the SSH server
ARG SSH_PUBLIC_KEY

# This is extracted from the link below
# https://dev.to/yakovlev_alexey/running-ssh-in-an-alpine-docker-container-3lop
RUN mkdir -p /root/.ssh \
    && chmod 0700 /root/.ssh \
    && echo "$SSH_PUBLIC_KEY" > /root/.ssh/authorized_keys \
    && apk add openrc openssh \
    && ssh-keygen -A \
    && echo -e "PasswordAuthentication no" >> /etc/ssh/sshd_config \
    && mkdir -p /run/openrc \
    && touch /run/openrc/softlevel

CMD ["-D", "-p", "30000", "-e"]
ENTRYPOINT ["/usr/sbin/sshd"]

