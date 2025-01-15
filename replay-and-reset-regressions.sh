function RUN (){
    dune exec tezt/tests/main.exe -- --reset-regressions --title "$1"
}

dune build tezt/

function all(){
    RUN 'Alpha: (mode client) RPC regression tests: delegates'
    RUN 'alpha: double baking (double baking followed by double attesting)'
    RUN 'Alpha: Test set consensus key - baker is not delegate'
    RUN 'Alpha: (mode light) RPC regression tests: adaptive_issuance'
    RUN 'alpha: double baking (valid double baking evidence)'
    RUN 'Alpha: Staking - test staking with delegate and staker in a simple scenario'
    RUN 'Alpha: Test drain delegate with (baker = delegate & consensus <> destination)'
    RUN 'Alpha: (mode light) RPC regression tests: votes'
    RUN 'Alpha: Test set consensus key - baker is delegate'
    RUN 'Alpha: Test drain delegate with (baker <> delegate & consensus = destination)'
    RUN 'Alpha: liquidity_baking_subsidy parameter is 1/16th of total baking rewards'
    RUN 'Alpha: Test drain delegate with (baker <> delegate & consensus <> destination)'
    RUN 'Alpha: Baker rewards'
    RUN 'Alpha: (mode client) RPC regression tests: adaptive_issuance'
    RUN 'Alpha: (mode proxy) RPC regression tests: votes'
    RUN 'alpha: double baking (payload producer receives the rewards for double baking evidence)'
    RUN 'alpha: participation monitoring (minimal participation)'
    RUN 'Alpha: (mode client) RPC regression tests: misc_protocol'
    RUN '(Quebec -> Alpha) constant migration'
    RUN 'Alpha: Test drain delegate with (baker = delegate & consensus = destination)'
    RUN 'Alpha: (mode light) RPC regression tests: misc_protocol'
    RUN 'alpha: participation monitoring (insufficient participation)'
    RUN 'alpha: double baking (double attesting followed by double baking)'
    RUN 'Alpha: (mode client) RPC regression tests: votes'
    RUN 'Alpha: weeklynet regression test'
    RUN 'Alpha: (mode proxy) RPC regression tests: adaptive_issuance'
    RUN 'Alpha: Testing DAL L1 integration (Use all available slots)'
}

function fixed_with_regressions_reset(){
    RUN 'Alpha: (mode client) RPC regression tests: delegates'
    RUN 'Alpha: Test set consensus key - baker is not delegate'
    RUN 'Alpha: (mode light) RPC regression tests: adaptive_issuance'
    RUN 'Alpha: Test drain delegate with (baker = delegate & consensus <> destination)'
    RUN 'Alpha: (mode light) RPC regression tests: votes'
    RUN 'Alpha: Test set consensus key - baker is delegate'
    RUN 'Alpha: Test drain delegate with (baker <> delegate & consensus = destination)'
    RUN 'Alpha: Test drain delegate with (baker <> delegate & consensus <> destination)'
    RUN 'Alpha: Baker rewards'
    RUN 'Alpha: (mode client) RPC regression tests: adaptive_issuance'
    RUN 'Alpha: (mode proxy) RPC regression tests: votes'
    RUN 'Alpha: (mode client) RPC regression tests: misc_protocol'
    RUN 'Alpha: Test drain delegate with (baker = delegate & consensus = destination)'
    RUN 'Alpha: (mode light) RPC regression tests: misc_protocol'
    RUN 'Alpha: (mode client) RPC regression tests: votes'
    RUN 'Alpha: weeklynet regression test'
    RUN 'Alpha: (mode proxy) RPC regression tests: adaptive_issuance'
    RUN 'Alpha: Testing DAL L1 integration (Use all available slots)'
}

function failing_checks(){
    RUN 'alpha: double baking (double baking followed by double attesting)'
    RUN 'alpha: double baking (valid double baking evidence)'
    RUN 'Alpha: Staking - test staking with delegate and staker in a simple scenario'
    RUN 'alpha: double baking (payload producer receives the rewards for double baking evidence)'
    RUN 'alpha: participation monitoring (minimal participation)'
    RUN '(Quebec -> Alpha) constant migration'
    RUN 'alpha: participation monitoring (insufficient participation)'
    RUN 'alpha: double baking (double attesting followed by double baking)'
}

failing_checks
