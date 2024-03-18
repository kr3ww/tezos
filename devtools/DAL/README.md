# IaC for DAL project

This folder contains various scripts to setup the infrastructure used for
testing the DAL project.

Order of deployment:

- docker-registry (only run once)
- state-bucket (only run once)
- preparation (run before any execution batch)
- experiment (run for each execution)
