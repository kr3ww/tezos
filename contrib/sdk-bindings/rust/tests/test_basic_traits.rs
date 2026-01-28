// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use paste::paste;
use tezos::hash::*;

// All keys were generated using `octez-client`

macro_rules! generate_tests {
    ($type_name:ident, $raw_h1:expr, $raw_h2:expr) => {
        paste! {
            #[test]
            fn [<test_ $type_name:lower _equality>]() {
                let h = <$type_name>::from_b58check($raw_h1).unwrap();
                let h1 = <$type_name>::from_b58check($raw_h1).unwrap();
                let h2 = <$type_name>::from_b58check($raw_h2).unwrap();

                assert_eq!(h, h1);
                assert_ne!(h, h2);
            }

            #[test]
            fn [<test_ $type_name:lower _display>]() {
                let h = <$type_name>::from_b58check($raw_h1).unwrap();
                assert_eq!(format!("{}", h), $raw_h1);
            }

            #[test]
            fn [<test_ $type_name:lower _debug>]() {
                let h = <$type_name>::from_b58check($raw_h1).unwrap();
                assert!(format!("{:?}", h).contains($raw_h1));
            }
        }
    };
}

generate_tests!(ChainId, "NetXxYTbFraUyya", "NetXquDoZ3qbg5J");

generate_tests!(
    BlockHash,
    "BLzGG2VsshDHBxmgWpMbUQKX8LWEMLLG3fEEE8NaGpEmh4NSjsZ",
    "BL4d8vHu4UQQ9D7ZSF4adpA9HcFm1oG8QfrnDpg1UmXXHiTUHkH"
);

generate_tests!(
    BlockMetadataHash,
    "bm3CAj51P94UFpocbSaCad4ZV3ziBk1wMV6JEZHmxhYKho4hQwmy",
    "bm4P1A7N7Fnqj6dwKSBws2gUkzHPcMoMTbBCd7rinKkWuNW8RECF"
);

generate_tests!(
    BlockPayloadHash,
    "vh1zrKd3QxBUBsaStgKNvTcxbktqM1j1hrB9NEZ8DTADhTTPF9sH",
    "vh1mDXhMoNdjoUQiMGy4LnNAW9bB7NUmsGtGaqi1fZQZ877cPUsA"
);

generate_tests!(
    OperationHash,
    "opS8V6vNeErpFcrmV8H3jA1F2GBwBfEBtz2vddXVQkVUnLSgaow",
    "op7o5avfAhSAnTb2TW12Ys5wA2Tujv4tzSAgmrx6NH8d5rEC7Wp"
);

generate_tests!(
    OperationListListHash,
    "LLob2Rk8yiUvMzfMcy6LA2cKKoSMuAKEEpcQpzmtDFcJ1kZQAPwZF",
    "LLoaomcz2e9pXakCQqda1imMcauvVeRd3iA1JHUwZH5JgaUSaRVoa"
);

generate_tests!(
    OperationMetadataHash,
    "r3PP2kRSMYMbfnYatcmCtxQFUCEDyCsVwH9K9QRBK58YFCH9A85",
    "r4oUxK7AwRmjHiavsf6YGEVtnv6Pq2ycqmoSrtY8Gw1bJJUoju2"
);

generate_tests!(
    OperationMetadataListListHash,
    "LLr1xNhvhXgaK1Z8iGjQrsVxLLQSJh1MEsC5FQmaJXnJaVzZ6dCKr",
    "LLr2L4Zoz5PmjfCq8yiZZyNKVgu5D4VQVNjTt8VQHnR6fgvabTSZg"
);

generate_tests!(
    ContextHash,
    "CoW1qdL39BYJp23Ap1UyfM5WEXkRvg6qRJf8SbYnGRnozf39kaac",
    "CoUoYob92w33CjfWUUngork7uK1zZunBw7F7Pohr7WmZ777nHtGa"
);

generate_tests!(
    ProtocolHash,
    "PsQoZqEds6DGnk4b22V752jihriXweWeYhzmRuePkPaUrKLqV2D",
    "Pt8rEKcGqpqjQjqxY8Csc6GSiH9cayAoBDbmifANkXmYft7Pcnw"
);

generate_tests!(
    ContractKt1Hash,
    "KT1G4D3W9cf86dzAmZBN9nwUn7sYh4DYMRb4",
    "KT1WPztCUj2wXnsXvgG6C3RnFe9pv2MY9Pv2"
);

generate_tests!(
    ContractTz1Hash,
    // sk: edsk2stcDLHYC5N5AFowvKTvdQ86zuqQCn7QsFBoFJUgYyHL4xSaYB
    "tz1XFq85mnnXhyhzpNEpxFvrkcuNtFBsSsVu",
    // sk: edsk2qWwwqoVa2XCiXeaihYVg6BfLcicR1TwC6vf63dCDYPh3qjR2g
    "tz1SUWNMC3hUdBRzzrbTbiuGPH1KFVifTQw7"
);

generate_tests!(
    ContractTz2Hash,
    // sk: spsk2YJesPtHH4swmdVdJpGXU1NLnpKiq2nicQFEtR5Eyb6i8Lju4z
    "tz2RcdU4n2PvJHUNYkS8FPuvcnFmBqEccxb4",
    // sk: spsk1nDmRj6hETy89DfJzHnmyFicx853ShpiLHLJAbg2Qu9gYdx35n
    "tz2PbzLDYrPAZS38BteBY7gqtnZfsTqHF2xu"
);

generate_tests!(
    ContractTz3Hash,
    // sk: p2sk37fQnziQeeWmZFuTDpf5Kn42BncafWsJ1wZ29yNUzNppV4eN8n
    "tz3S6P2LccJNrejt27KvJRb3BcuS5vGghkP8",
    // sk: p2sk3heCRmbfiArx8so4SBevK8t7mPGRqBN8eAYTzZJPWnu6LadRbM
    "tz3hqqamVC1G22LACFoMgcJeFKZgoGMFSfSn"
);

generate_tests!(
    ContractTz4Hash,
    // sk: BLsk2rrqeqLp7ujt4NSCG8W6xDMFDBm6QHoTabeSQ4HjPDewaX4F6k
    "tz4F2fxv7sKQx9wyoRMteoJwZEZnV9WFU2wL",
    // sk: BLsk2SdiXbRuYrWkfkSDbN1tCBGjGV7tTHxjVrokaiJsv17rDd8scd
    "tz4Uzyxg26DJyM4pc1V2pUvLpdsR5jdyzYsZ"
);

generate_tests!(
    CryptoboxPublicKeyHash,
    "idtRKTCUq4s6yqeCRDaSnoTJFsnQeU",
    "idqUcscgRdEK9pRBXYCAUTN9q4fjhk"
);

generate_tests!(
    PublicKeyEd25519,
    // sk: edsk4BYt5bFFa7rHeoZSxgbTUJFYJjSynS9tFgFBzjQpRTL4Gku2x2
    "edpkuWbLgKBsLVDE5dn678Y4ogZUjBQtCdh4HebhfJ9CaTR2o6WpFp",
    // sk: edsk4QUBg4kqJD5u5mvkwWe6qnmimoL3sAy8v2vDWEnWPbJeEcMMZp
    "edpktvpansLmKrvHCS1aWkFHS6gJdSd5haH1Z74MJFAAeNDSuSgHBH"
);

generate_tests!(
    PublicKeySecp256k1,
    // sk: spsk236JVFEqgJtsg4EbVeMjcppsumD1CdwNiBnP1YWeDhHubWRh1Z
    "sppk7ZMef32rXEYsxrAE7jjLVqrcbHPRA3ikSSrywzREro52PPKU42B",
    // sk: spsk36wmmgfs88ffW7ujgw9wm511zhZUkM4GnsYxhHMD9ZDy1AsKRa
    "sppk7bo7kcRyjajZaAqEfqdtCNx3wgizhJPFqaEuisncbDFMgn6v4iP"
);

generate_tests!(
    PublicKeyP256,
    // sk: p2sk3ne2WApaPmU9QiBK7BKgaSi18YB2J7Sv81YMykyFwWaYYyAoHz
    "p2pk674NNbXHqaDT5HcDuLJrR3csgjdLNrq4yMUXD1zMrx4uTcwEPzA",
    // sk: p2sk3EC67qL8iPQv6o2j14bgqKR6JaPBahXHpZFypVCGkbeMvv5H5G
    "p2pk66iANdYfcK2wd3rvvPACnHSHjN3PDFSjCkTmGY54rayykNs9Mdd"
);

generate_tests!(
    PublicKeyBls,
    // sk: BLsk1wk9JVZKhzsdHExkMR2kAPeZrdtpLaACTMtwxzvavje3n22msQ
    "BLpk1uJ3JLHwYWUrpk6rPmZ4jAjCzbQ3xjkW7HgumJMcT8WRiwTbYdzU9dF4mKK1hP4DaYvvCfZB",
    // sk: BLsk2CJPzPttewLrtdN5cTg6bXfMM2goVvMRKh2b9MPGZiZMcnKhwC
    "BLpk1zYRUvTi2pEQDhDNqpHCAR4Mocz3izibPgQCNJTBP8wA8cyGMMCadqbsU6Gj2WDqNQmKQhM8"
);

generate_tests!(
    SeedEd25519,
    "edsk3n7PjKQanQ7CgDcdM1P5jhJxz8VWu5Wf3ZQCvd8WyrQaG2wX4y",
    "edsk3woC6tZLE2bnJA8V38HamWS1Ump416pGQJ4ZvgRpKU3XB4P8Qu"
);

generate_tests!(
    SecretKeyEd25519,
    "edsk3RuMYVPLgJxK3wQRJ7eD3Xe4XgWkA4zF6yPxJtphFXhfzEq7rk",
    "edsk3ksFT7jXqYHtp78mRNHLsfEo1ukkdys2hAagMmB9SsCQmaNawK"
);

generate_tests!(
    SecretKeySecp256k1,
    "spsk1V95uCpXNb5FdrfBgMNPvZ6DycgPhcfCL9Vj8LW5MQjCdecCby",
    "spsk3L67tmSyTqsxMk4qWzX3moJrucSs8SG6qwgYKd7yFvJyNysWSw"
);

generate_tests!(
    SecretKeyP256,
    "p2sk2Mx6Lzt2y8dV4NEyvwkd8HeMNst38ioFZEJ3zNqnp8ptFXF64Z",
    "p2sk31efjRCG663vtM7cMxsGpubkhXdD3AJ9nTHE1gTanmCZoWDRqw"
);

generate_tests!(
    SecretKeyBls,
    "BLsk33Gc2uXfpzLLrqLrTUgHyTqWyKQFuSkW5Ag3fu81dR2RFtiNBJ",
    "BLsk2dZx3hwEhPcuinehoA2gYAZKfNVtdu1ypL3NnnnvuHgXEokvBb"
);

generate_tests!(
    EncryptedSecretKeyEd25519,
    "edesk1heVoQYcChKupZj9GMkY1j5mfEjhEAuR28z6tKsgaLHn2yhrCReyG3SeY2L7KjdLGTJ53Er4DhJW2JppAGz",
    "edesk1GjhjyLnRSS6E5VGNdur2AuhSgFrcJDPi6k5XsErBeN4ntfMDjwmFYx1qfGW3rsNMykm9ZLcP8fjtAqVE5k"
);

generate_tests!(
    EncryptedSecretKeySecp256k1,
    "spesk1aSe6HLtPM3dmfvEf8WZn3tZpc94sEvXostjQBKRk11ZQsxDG8MqdkmY6dofuZ3uJ4BnUeGz5JvGjXGk6Mt",
    "spesk219wU7qZeENHfmobFCwLV2FP2BujugX4Cfn4GKsH3CNkdPMbj7j9gH4gznJnFfKWWiUocMhQVcSN9KNUfgr"
);

generate_tests!(
    EncryptedSecretKeyP256,
    "p2esk2TMXro38xJn237Gby1t5UeqFygeCTRbR4jiHvGrhcWmAYwmqqnV5idFvAywKhuDgfCmaU5xtqcjMH6wbrM6",
    "p2esk284Qy8tmMng9YihrRRVRkhGUPPXqXETQAcSraoVy4DzJJPZmenmh38aXfqfpeTSZqmaWUvdmmKV64aEFp53"
);

generate_tests!(
    EncryptedSecretKeyBls,
    "BLesk1VhimkyvG2aLwE3cqJcMbPMMNsargoeHs4ZquxLbcU7NjBuNZi49mfajxRnJQKtjkB9B2QxymmNiFQdjVy3",
    "BLesk1PfQpi5DXHV2owEi4nRDUhcT7JHDBS174b3aM7K3gH9jf9ohPSwXzDVvuK41BNskETj5Z7ZUfqtwRbsKkRb"
);

generate_tests!(
    UnknownSignature,
    // sk: spsk36wmmgfs88ffW7ujgw9wm511zhZUkM4GnsYxhHMD9ZDy1AsKRa
    // msg: "a"
    "sigaeDzBgzkdvQRhYV2YUFpzYGE19bRe62YdZnnodZMDSXD9P97jBro2v8W2o8a1wRxfJEWJpLEbv2W1TM8jKqBdFCCuKcDp",
    // sk: spsk2YJesPtHH4swmdVdJpGXU1NLnpKiq2nicQFEtR5Eyb6i8Lju4z
    // msg: "a"
    "sigmstyCA7dwXvY7UXo8mkUG47WPCybhngBYvHokpnReuZdKZwPoXK8aKp4sEZgAhxeJsnNyJ68Q4zdJyJuSw25JTjxgtVpA"
);

generate_tests!(
    Ed25519Signature,
    // sk: edsk2stcDLHYC5N5AFowvKTvdQ86zuqQCn7QsFBoFJUgYyHL4xSaYB
    // msg: "a"
    "edsigtmnB915emZPLVrk7oyuRtZXrYhc2ychu5e7kHHSd7LUmiCReV5C16HCNXxt6hnnWxSKQmHFvuNZzUm5K1BKWBM2vejS4T1",
    // sk: edsk2qWwwqoVa2XCiXeaihYVg6BfLcicR1TwC6vf63dCDYPh3qjR2g
    // msg: "a"
    "edsigtxuEw21vZaZYaamHwkdCb2XXVAG45hmaHE6QjEMGdNst3WJ1UYFK5R1HY7UtBJ7ZuU1ud52LPE7YPWPYSNbRDBArr39oAv"
);

generate_tests!(
    Secp256k1Signature,
    // sk: spsk2YJesPtHH4swmdVdJpGXU1NLnpKiq2nicQFEtR5Eyb6i8Lju4z
    // msg: "a"
    "spsig1N6Qd7PqszxEba1k2E4S3Zf75FLtcr6MQ4UXNJLpEQxkwXJ97hVzBMkxWs2CWF73Q729xBvuCD7ZsuxtG8VADob8g9HWxY",
    // sk: spsk1nDmRj6hETy89DfJzHnmyFicx853ShpiLHLJAbg2Qu9gYdx35n
    // msg: "a"
    "spsig1SRGvxX8B746NBT1gS5AtUWYRwZx7SFv8LWUFYDegmCiW7b4dt3ZXU1MmokYHDQEa2JiEUpnKEteaPx7fRMsyeQ5NizEC7"
);

generate_tests!(
    P256Signature,
    // sk: p2sk37fQnziQeeWmZFuTDpf5Kn42BncafWsJ1wZ29yNUzNppV4eN8n
    // msg: "a"
    "p2sigqusPxJeh3NDzdCPdfk6UecDjL99MowfGGtV9i1PibkZ8XX6geDRsegSkKtqwuc93uuHS42vbpGF7wxbzExuVDZNXjp9Xh",
    // sk: p2sk3heCRmbfiArx8so4SBevK8t7mPGRqBN8eAYTzZJPWnu6LadRbM
    // msg: "a"
    "p2sigak11zwxUbQi33u35Q7A3vpvrZz4kyaDmnkXC3ZpzoGzske9rdNhnAw6wKAvp9jLGPoLPstXVtUXxKi1V12mnp8EQaw4db"
);

generate_tests!(
    BlsSignature,
    // sk: BLsk2rrqeqLp7ujt4NSCG8W6xDMFDBm6QHoTabeSQ4HjPDewaX4F6k
    // msg: "a"
    "BLsigBRM1iKtzTgi3iThgPALG9GamDf3ecXFB1ZkEGNanPV9PbxKsuxtHgtMT1puDao9ns7UvJSds3zAma9ogpRqrh9GuL8dM2vEdRJtGGyLm3WA11f3DJqMqAcXs3mmuaNFsiPAH5WWGL",
    // sk: BLsk2SdiXbRuYrWkfkSDbN1tCBGjGV7tTHxjVrokaiJsv17rDd8scd
    // msg: "a"
    "BLsigBjCT4gTkW7e3yaWrum16tApsZNxw12NQxjpJTTQJyjVt4yJeNjnqxNrzKzrLQ2VqkcJr8djGUeDS3fmgoDn4kukS5zEMGPxGaduG5nrpMd5Vzkray9D9nzpcakWrscVf11KzkH4A6"
);

generate_tests!(
    NonceHash,
    "nceVxhf9RaBy7Tj2aaYSP3uMsmTTGmFyYSHDMfAGdJatvV5Tjb536",
    "nceVN61EZV8NkdGLKi9EWiRaCkPQLcqpWyitFR4KNq2qgMnvvHWX3"
);

generate_tests!(
    OperationListHash,
    "LowJ8CtmSHYnrcLwLEiiUJZLP2g2VX4SyeKFZKZakRmwpkKfZZDw",
    "LoxCxrCgg7HzRQghfhA6z28j6f7qnW6UuJnTvReTSxwgWEEqwHmx"
);

generate_tests!(
    SmartRollupHash,
    "sr1HCEKvdLEhN4mVjuX81q3krevDBcmkPtJG",
    "sr1Q6U829QvffhFbCJEquiQUoWrKrdyEee2t"
);

generate_tests!(
    ScriptExprHash,
    "expru1UgFJrzS2Z4p1G1Zdoy3Miq7SfwWfeE1EqroAoKRYh4GdVFEe",
    "exprv9Egh1atCNMXboZzYBYZPpBUYZ9Fc6aio4G8QsiVnKZs8rVB7i"
);

generate_tests!(
    Contract,
    // sk: edsk4BYt5bFFa7rHeoZSxgbTUJFYJjSynS9tFgFBzjQpRTL4Gku2x2
    "tz1Pta3ShQiC5uZRjfivFUmYQYd4Lai1vJrU",
    "KT1DvqNXfdigfmDeh2zyF9Q4mTFruyUr1rmv"
);

generate_tests!(
    PublicKey,
    // sk: spsk1ppL4ohtyZeighKZehzfGr2p6dL51kwQqEV2N1sNT7rx9cg5jG
    "sppk7cW8fKpjrM2713enEhvk6e5xhctLdhVCbE2YzMLCmNBHhphH4zE",
    // sk: BLsk27Wo9tVS8XbNDfCD7X9FnQBwZ4o2gQCZxXkJRmdFYoUTvuTu1S
    "BLpk1xwPVMQMstf4Nt41TGYeFNeck9RQJ7pHGqWpJQYgsQqGSPnhfoMMmU6fTzr1BD3mPLyzCoQB"
);

generate_tests!(
    PublicKeyHash,
    // sk: edsk3x51ok91omWQd5ZBzBuMV3pjCyFCjxh4fyoTRJ4QYuk59sjZch
    "tz1XnHxtAwqiJzwNicuU1A1haG2RW5sxJ2VJ",
    // sk: p2sk432A1xe56akKM7n8vk4g7tSyTTWodJgcwwH9mSmA6jjrApUB3F
    "tz3co4CsEMspEpBC7TstUupntak7zTixZyhH"
);

generate_tests!(
    Signature,
    // sk: edsk3x51ok91omWQd5ZBzBuMV3pjCyFCjxh4fyoTRJ4QYuk59sjZch
    // msg: "a"
    "edsigtzr9dzEN2jY59fMGEoFb1X99KPg5JaJzDsDTLraJgxHKQQEp6XMcXYEAAjV1oJno67WQCf1z3KxhYE8jWUmLLfz113HM19",
    // sk: p2sk432A1xe56akKM7n8vk4g7tSyTTWodJgcwwH9mSmA6jjrApUB3F
    // msg: "a"
    "p2siggqoZAEkNVcW6Xebq1rzPwn3qj4sEFuiePhbinCFpMNmpDXVKBSETJHJKS8yNtZYT27HGBkcUNLG3AqHFb3QMCfiQ957s1"
);
