let dummy_job =
  Tezos_ci.job
    ~__POS__
    ~image:Common.Images.alpine
    ~stage:Common.Stages.start
    ~name:"dummy"
    ["exit 0"]
