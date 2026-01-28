// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

use tezos::{hash::*, Error};
use tezos_crypto_rs::base58;

macro_rules! test_b58check {
    ($name:ident, $ty:ty, $($b58:expr),+ $(,)?) => {
        #[test]
        fn $name() {
            $(
                let value = <$ty>::from_b58check($b58).expect(&format!(
                    "Converting {} into {} should succeed",
                    $b58,
                    stringify!($ty)
                ));
                let b58 = value.to_b58check();
                assert_eq!(b58, $b58, "Value must not have changed");
            )+
        }
    };
}

// All keys were generated using `octez-client`

test_b58check!(
    chain_id_decode_encode,
    ChainId,
    "NetXxYTbFraUyya",
    "NetXquDoZ3qbg5J",
    "NetXk1u5yNm8sZ8"
);

test_b58check!(
    block_hash_decode_encode,
    BlockHash,
    "BKiHLREqU3JkXfzEDYAkmmfX48gBDtYhMrpA98s7Aq4SzbUAB6M",
    "BMa4rETz3gBbgRfTNp1swZL9GbUSSCf2riufwBDav26xEDsEmGe",
    "BLJWtjDMGwa31xTPsyeTBSCuxzUPBMcXehfXJ4v2aShHm3VYWvm"
);

test_b58check!(
    block_metadata_hash_decode_encode,
    BlockMetadataHash,
    "bm3CAj51P94UFpocbSaCad4ZV3ziBk1wMV6JEZHmxhYKho4hQwmy",
    "bm4P1A7N7Fnqj6dwKSBws2gUkzHPcMoMTbBCd7rinKkWuNW8RECF",
    "bm3WA1bjBWKJhLjVpZ2i5XNM23gbEC9VRHeBDFsmyYaprTBXb34K"
);

test_b58check!(
    block_payload_hash_decode_encode,
    BlockPayloadHash,
    "vh1zrKd3QxBUBsaStgKNvTcxbktqM1j1hrB9NEZ8DTADhTTPF9sH",
    "vh1mDXhMoNdjoUQiMGy4LnNAW9bB7NUmsGtGaqi1fZQZ877cPUsA",
    "vh2Aba5Ndruwphd5qbmq36ZYRCfJsmxSUhTLNarKQySQkN3gVY6z"
);

test_b58check!(
    operation_hash_decode_encode,
    OperationHash,
    "opS8V6vNeErpFcrmV8H3jA1F2GBwBfEBtz2vddXVQkVUnLSgaow",
    "op7o5avfAhSAnTb2TW12Ys5wA2Tujv4tzSAgmrx6NH8d5rEC7Wp",
    "oo9iwWE7oyTF575GpdDQ4EE7VFdzj1LhNSA3AGdQ9ouB8EsBfUR"
);

test_b58check!(
    operation_list_list_hash_decode_encode,
    OperationListListHash,
    "LLob2Rk8yiUvMzfMcy6LA2cKKoSMuAKEEpcQpzmtDFcJ1kZQAPwZF",
    "LLoaomcz2e9pXakCQqda1imMcauvVeRd3iA1JHUwZH5JgaUSaRVoa",
    "LLoZwU7pKu8myb3cDEWPcDy958d7GrTRLk6tRrNNrhUCbCJwo2GgF"
);

test_b58check!(
    operation_metadata_hash_decode_encode,
    OperationMetadataHash,
    "r3PP2kRSMYMbfnYatcmCtxQFUCEDyCsVwH9K9QRBK58YFCH9A85",
    "r4oUxK7AwRmjHiavsf6YGEVtnv6Pq2ycqmoSrtY8Gw1bJJUoju2",
    "r34MZM9t9LZVvstGfVWXxedZJDNbNrtLvGFtXq4JWqU2sE2fPAW"
);

test_b58check!(
    operation_metadata_list_list_hash_decode_encode,
    OperationMetadataListListHash,
    "LLr1xNhvhXgaK1Z8iGjQrsVxLLQSJh1MEsC5FQmaJXnJaVzZ6dCKr",
    "LLr2L4Zoz5PmjfCq8yiZZyNKVgu5D4VQVNjTt8VQHnR6fgvabTSZg",
    "LLr1VtMucb3CVcZ8UXZMJTcFVhh6g1Gh8R2vpgRtmWpmi8f2JAL2U"
);

test_b58check!(
    context_hash_decode_encode,
    ContextHash,
    "CoW1qdL39BYJp23Ap1UyfM5WEXkRvg6qRJf8SbYnGRnozf39kaac",
    "CoUoYob92w33CjfWUUngork7uK1zZunBw7F7Pohr7WmZ777nHtGa",
    "CoWFqMfghCVYD5naKAu3xvEnHR9MYJaLc5f65Pb3WU3EfQeBurAy"
);

test_b58check!(
    protocol_hash_decode_encode,
    ProtocolHash,
    "PsQoZqEds6DGnk4b22V752jihriXweWeYhzmRuePkPaUrKLqV2D",
    "Pt8rEKcGqpqjQjqxY8Csc6GSiH9cayAoBDbmifANkXmYft7Pcnw",
    "PsLSw4YuqXrvST3cjkBGAu2cRePQiR8mmHmwNK4kyhwqbzExwwJ"
);

test_b58check!(
    kt1_decode_encode,
    ContractKt1Hash,
    "KT18amZmM5W7qDWVt2pH6uj7sCEd3kbzLrHT",
    "KT1BzqPeYDt8xWmgjkGJupRtdxMsZS37Xm7U",
    "KT1Bt81PD1FwEw8cou8z391vdWAKtLaEnC8z"
);

test_b58check!(
    tz1_decode_encode,
    ContractTz1Hash,
    // sk: edsk3x51ok91omWQd5ZBzBuMV3pjCyFCjxh4fyoTRJ4QYuk59sjZch
    "tz1XnHxtAwqiJzwNicuU1A1haG2RW5sxJ2VJ",
    // sk: edsk4SenVUqrMHWdTeFYJjiaaca6fknytDiuGQU7ajYRb9PAbnVGnQ
    "tz1boqHzeKkj9PQADR9Mi5M4g7ZG6H6GB9vH",
    // sk: edsk3bzAuhsBVhQQEv6Etw9sTKxTSDibZeL7KtCL2yR1JqYkveBQYP
    "tz1eqRUimrbpRLHNA5AXdy6W7PTgg9D2HN9v"
);

test_b58check!(
    tz2_decode_encode,
    ContractTz2Hash,
    // sk: spsk1ppL4ohtyZeighKZehzfGr2p6dL51kwQqEV2N1sNT7rx9cg5jG
    "tz2GNQB7rXjNXBX6msePzQ2nBWYUUGutYy5p",
    // sk: spsk2zo4cRNi9sug8gYxuHdsTEMTd4E9AocQgKQHa7jpGAUgTmyLNT
    "tz2P3S1BaGfk3iYx4SqreSrtuYn6SrNmi9Lv",
    // sk: spsk23JB4h2W5ENd2crjGKsA34zypusf6wUVKrF1FqaXTKr14Q34FC
    "tz2WZLZHSw8B68GJUgZv9DUxWqjwthufjQNC"
);

test_b58check!(
    tz3_decode_encode,
    ContractTz3Hash,
    // sk: p2sk432A1xe56akKM7n8vk4g7tSyTTWodJgcwwH9mSmA6jjrApUB3F
    "tz3co4CsEMspEpBC7TstUupntak7zTixZyhH",
    // sk: p2sk2oSmUaRFjmsEJsN2snjqjpukFgnU2ckU42Zzcrv8ENbdHN7Mo4
    "tz3QYoVSqDrAk3NGyAVMjHcySPRC7wdQVn35",
    // sk: p2sk3fDwpNx9XcZPfEDYG6SEwkusFXoBWzmU5XdRYQEfhogqg8LWXC
    "tz3eDXNLkrXEPNQpej2fCZ1UFBGxrQrWWAfB"
);

test_b58check!(
    tz4_decode_encode,
    ContractTz4Hash,
    // sk: BLsk27Wo9tVS8XbNDfCD7X9FnQBwZ4o2gQCZxXkJRmdFYoUTvuTu1S
    "tz4Quq6VcCeJVmCknjzTX5kcrhUzcMruoavF",
    // sk: BLsk1iG7UN2QRpTtnv3PX2puiD4jfLV9nWDXvYyxKJF1s8M7B8TqgT
    "tz4BKXhJniU9ubJsVzpwF8jU5mMEAt4Aq9zb",
    // sk: BLsk2hCntrEFrv1jubGkYN9ofDaZZNFQykDAFwJY8wRQuEAoYo4Gdj
    "tz4Bi7vLugwaqdTYpdfH9kJ2p9F3nVazywru"
);

test_b58check!(
    cryptobox_publickey_hash_decode_encode,
    CryptoboxPublicKeyHash,
    "idtRKTCUq4s6yqeCRDaSnoTJFsnQeU",
    "idqUcscgRdEK9pRBXYCAUTN9q4fjhk",
    "idrn55AtdxqRJ4kQrvHRuDDbXik5yL"
);

test_b58check!(
    edpk_decode_encode,
    PublicKeyEd25519,
    // sk: edsk3x51ok91omWQd5ZBzBuMV3pjCyFCjxh4fyoTRJ4QYuk59sjZch
    "edpkuD7aFMY3wQ2TVfVC9BJ6SdLVnZgnt67mTUuvkn8wo9v6Bqq48G",
    // sk: edsk4SenVUqrMHWdTeFYJjiaaca6fknytDiuGQU7ajYRb9PAbnVGnQ
    "edpkuX8Dn6QhSBjrB4JSrcopTPVAox3FaPXUwuX2gurhkrxce3Fyb8",
    // sk: edsk3bzAuhsBVhQQEv6Etw9sTKxTSDibZeL7KtCL2yR1JqYkveBQYP
    "edpktz6G8xD5WNFm7yo32eXKQ8fN1abBT79FVDy6tNdqbYMqF2WYWr"
);

test_b58check!(
    sppk_decode_encode,
    PublicKeySecp256k1,
    // sk: spsk1ppL4ohtyZeighKZehzfGr2p6dL51kwQqEV2N1sNT7rx9cg5jG
    "sppk7cW8fKpjrM2713enEhvk6e5xhctLdhVCbE2YzMLCmNBHhphH4zE",
    // sk: spsk23JB4h2W5ENd2crjGKsA34zypusf6wUVKrF1FqaXTKr14Q34FC
    "sppk7afn3Eqg6e2rxFQ3tRGzTdJwhAgGbcoLrycTe7VCskUUxsoiXc7",
    // sk: spsk2zo4cRNi9sug8gYxuHdsTEMTd4E9AocQgKQHa7jpGAUgTmyLNT
    "sppk7ZsbvZ7iLwzVugSsdLGH69ynmtazHTmRhkJDWdDohAMb9kP24s6"
);

test_b58check!(
    p2pk_decode_encode,
    PublicKeyP256,
    // sk: p2sk432A1xe56akKM7n8vk4g7tSyTTWodJgcwwH9mSmA6jjrApUB3F
    "p2pk65g1jMTQnMmLCRELobvVR8WAx7A89qyLVHSRNzTZ7mLDgx28fGD",
    // sk: p2sk2oSmUaRFjmsEJsN2snjqjpukFgnU2ckU42Zzcrv8ENbdHN7Mo4
    "p2pk66AzSvQAQxCu8Xopppon2mKGMo4aZMU3fFezUbpFgC8W28mQZjE",
    // sk: p2sk3fDwpNx9XcZPfEDYG6SEwkusFXoBWzmU5XdRYQEfhogqg8LWXC
    "p2pk67Z5iGAKqrCBjdwGQbi9aSAJJy4fpdaN44D4p27aHobqGdb75zH"
);

test_b58check!(
    blpk_decode_encode,
    PublicKeyBls,
    // sk: BLsk27Wo9tVS8XbNDfCD7X9FnQBwZ4o2gQCZxXkJRmdFYoUTvuTu1S
    "BLpk1xwPVMQMstf4Nt41TGYeFNeck9RQJ7pHGqWpJQYgsQqGSPnhfoMMmU6fTzr1BD3mPLyzCoQB",
    // sk: BLsk1iG7UN2QRpTtnv3PX2puiD4jfLV9nWDXvYyxKJF1s8M7B8TqgT
    "BLpk1zYvZXpQXWa5YNjdR4DukE8jGUu7hpdZrUNVgnxjgVSsvGYX6EHe6mkEDHPeoM7R3t6gzeMD",
    // sk: BLsk2hCntrEFrv1jubGkYN9ofDaZZNFQykDAFwJY8wRQuEAoYo4Gdj
    "BLpk1oUy2wCHf2tCovbqnqmQzu2KaFe137a3VVV7xn8uD5TdAsWtpXVKkSMoZYJPFYxxg2Cq4XLu"
);

test_b58check!(
    seed_ed25519_decode_encode,
    SeedEd25519,
    "edsk3n7PjKQanQ7CgDcdM1P5jhJxz8VWu5Wf3ZQCvd8WyrQaG2wX4y",
    "edsk3woC6tZLE2bnJA8V38HamWS1Ump416pGQJ4ZvgRpKU3XB4P8Qu",
    "edsk4Qg6V4JWq2ebVifZA8rQzU2fWTnKjC3DDxAML1ePcKFjM59TcM"
);

test_b58check!(
    edsk_decode_encode,
    SecretKeyEd25519,
    "edsk3RuMYVPLgJxK3wQRJ7eD3Xe4XgWkA4zF6yPxJtphFXhfzEq7rk",
    "edsk3ksFT7jXqYHtp78mRNHLsfEo1ukkdys2hAagMmB9SsCQmaNawK",
    "edsk4EQe4XRJvKyDE1mFqH6twubb1an8x7uYfeMosRNcCKWn6kL6L9"
);

test_b58check!(
    spsk_decode_encode,
    SecretKeySecp256k1,
    "spsk1V95uCpXNb5FdrfBgMNPvZ6DycgPhcfCL9Vj8LW5MQjCdecCby",
    "spsk3L67tmSyTqsxMk4qWzX3moJrucSs8SG6qwgYKd7yFvJyNysWSw",
    "spsk3B9FTz9oUMx1Lc8xyNTiWvPUymRGfGvtNeRZi15HGXWtSR241Y"
);

test_b58check!(
    p2sk_decode_encode,
    SecretKeyP256,
    "p2sk2Mx6Lzt2y8dV4NEyvwkd8HeMNst38ioFZEJ3zNqnp8ptFXF64Z",
    "p2sk31efjRCG663vtM7cMxsGpubkhXdD3AJ9nTHE1gTanmCZoWDRqw",
    "p2sk3sHBk6vuBYG4Mc5uos2mFzjsWZCh4qTcdcgoHY8tqmorxP9Y45"
);

test_b58check!(
    blsk_decode_encode,
    SecretKeyBls,
    "BLsk33Gc2uXfpzLLrqLrTUgHyTqWyKQFuSkW5Ag3fu81dR2RFtiNBJ",
    "BLsk2dZx3hwEhPcuinehoA2gYAZKfNVtdu1ypL3NnnnvuHgXEokvBb",
    "BLsk3LwyWcUWCm7RrhfZJN7BkCqLLU3BAf6GpXJZSaycYSyLSsenPr"
);

test_b58check!(
    edesk_decode_encode,
    EncryptedSecretKeyEd25519,
    "edesk1heVoQYcChKupZj9GMkY1j5mfEjhEAuR28z6tKsgaLHn2yhrCReyG3SeY2L7KjdLGTJ53Er4DhJW2JppAGz",
    "edesk1GjhjyLnRSS6E5VGNdur2AuhSgFrcJDPi6k5XsErBeN4ntfMDjwmFYx1qfGW3rsNMykm9ZLcP8fjtAqVE5k",
    "edesk1PZEkXcv77hmGmSGYu4LYXKfrpU31C9maLeNzRB8TqZyM6V4PdeibDhhh6jGW4a2BrdEwRBEiZGmcuHbodd"
);

test_b58check!(
    spesk_decode_encode,
    EncryptedSecretKeySecp256k1,
    "spesk1aSe6HLtPM3dmfvEf8WZn3tZpc94sEvXostjQBKRk11ZQsxDG8MqdkmY6dofuZ3uJ4BnUeGz5JvGjXGk6Mt",
    "spesk219wU7qZeENHfmobFCwLV2FP2BujugX4Cfn4GKsH3CNkdPMbj7j9gH4gznJnFfKWWiUocMhQVcSN9KNUfgr",
    "spesk1XTBqeSVUatisfFGMLC6rgcD8imQguU3EshbzqtfLHR5ZfTvTx5tVxiQihArbgi4KRa8PApCv79ttvvJJax"
);

test_b58check!(
    p2esk_decode_encode,
    EncryptedSecretKeyP256,
    "p2esk2TMXro38xJn237Gby1t5UeqFygeCTRbR4jiHvGrhcWmAYwmqqnV5idFvAywKhuDgfCmaU5xtqcjMH6wbrM6",
    "p2esk284Qy8tmMng9YihrRRVRkhGUPPXqXETQAcSraoVy4DzJJPZmenmh38aXfqfpeTSZqmaWUvdmmKV64aEFp53",
    "p2esk245YZqqeaHATpY77u6jC5wJvgQEYUtz6XXw68L2Qqoh2D5wBQ4U6wWWqs2YhkJL4LBmofUpbPNRMWgYX5dN"
);

test_b58check!(
    blsesk_decode_encode,
    EncryptedSecretKeyBls,
    "BLesk1VhimkyvG2aLwE3cqJcMbPMMNsargoeHs4ZquxLbcU7NjBuNZi49mfajxRnJQKtjkB9B2QxymmNiFQdjVy3",
    "BLesk1PfQpi5DXHV2owEi4nRDUhcT7JHDBS174b3aM7K3gH9jf9ohPSwXzDVvuK41BNskETj5Z7ZUfqtwRbsKkRb",
    "BLesk1gxb9ruGgQcbMXhQMztTU8PkKvqCdGYtU3UBbXutDCAa58nvj1dDT9QdD54gte5X2GxywLLdn7YhxTW1zvT"
);

test_b58check!(
    unknown_sig_decode_encode,
    UnknownSignature,
    // sk: edsk4QUBg4kqJD5u5mvkwWe6qnmimoL3sAy8v2vDWEnWPbJeEcMMZp
    // msg: "a"
    "sigWrzQCbre6B7VLP4kGntoQGrEBLLvc8cFPySNiDj5m2cTd4DfJG2feBLhgyjtHcTiLenwrActDgp9y6pxp3MS5m5sqVCY2",
    // sk: spsk36wmmgfs88ffW7ujgw9wm511zhZUkM4GnsYxhHMD9ZDy1AsKRa
    // msg: "a"
    "sigaeDzBgzkdvQRhYV2YUFpzYGE19bRe62YdZnnodZMDSXD9P97jBro2v8W2o8a1wRxfJEWJpLEbv2W1TM8jKqBdFCCuKcDp",
    // sk: p2sk3EC67qL8iPQv6o2j14bgqKR6JaPBahXHpZFypVCGkbeMvv5H5G
    // msg: "a"
    "sigTCLMigPjVA1ogWQP16sp6DpcAb3Wf4wkxUWDBHUa8wuixro5AVQLkWCGtBH91iYdcDLwPqW2yFs2XppXfBdbCSdbD3v9f",
);

test_b58check!(
    edsig_decode_encode,
    Ed25519Signature,
    // sk: edsk3x51ok91omWQd5ZBzBuMV3pjCyFCjxh4fyoTRJ4QYuk59sjZch
    // msg: "a"
    "edsigtditBCndqgbQf4qrDzUoLjhq79VfxfRzsBp7EctpgPP1Qn3EPuTVjxSt1qyxvyEW9S3HCd4XyehT2tAcG2ATPDaYyjZaLJ",
    // sk: edsk3bzAuhsBVhQQEv6Etw9sTKxTSDibZeL7KtCL2yR1JqYkveBQYP
    // msg: "a"
    "edsigthTMTuJH36sQh1WKF38eqUfiEQmwEQ2nXRVrbK7HfMBXcwHHzG82KDqRSisnD2WfTS6eXyAX5rdgMZYmNsRp8avzd3jwFT",
    // sk: edsk4SenVUqrMHWdTeFYJjiaaca6fknytDiuGQU7ajYRb9PAbnVGnQ
    // msg: "a"
    "edsigtZshmKGFiAWriGGMshFaN33jU2tmcJCnVWtvZZhBYZSV7eom23TZwbZXHzAmoPABkSFLKcuY6X9vSnTA5JSHGbaQuZ7Ctu"
);

test_b58check!(
    spsig_decode_encode,
    Secp256k1Signature,
    // sk: spsk1ppL4ohtyZeighKZehzfGr2p6dL51kwQqEV2N1sNT7rx9cg5jG
    // msg: "a"
    "spsig1Dm7vPsHHTNdeYrTYtyBjEgwmdcMpCRBEHctmE63qQ4Cbt78sNxLYFG2qQq7ouQwqAqH2hGXr7fi2fAJh2WLUtvDFbSH2e",
    // sk: spsk2zo4cRNi9sug8gYxuHdsTEMTd4E9AocQgKQHa7jpGAUgTmyLNT
    // msg: "a"
    "spsig1cE884sh2m6HFgeriSwdGgMcQMaqPg6gBoGtqqV6od65JTYRx6WrBvVGUKzKAXdxGiLuKeaAVjsw1yyXQRnWRqWCVBV2xJ",
    // sk: spsk23JB4h2W5ENd2crjGKsA34zypusf6wUVKrF1FqaXTKr14Q34FC
    // msg: "a"
    "spsig1B4v8Y3utL198jHebkdienXhTRbBhkSwjzH1KARWuw7qDFLqQZ1NdP6ybVT1pyyHYCuu36wsCztmeCUYa7mkunvkr1Fp8f"
);

test_b58check!(
    p2sig_decode_encode,
    P256Signature,
    // sk: p2sk432A1xe56akKM7n8vk4g7tSyTTWodJgcwwH9mSmA6jjrApUB3F
    // msg: "a"
    "p2sigqUk7jhcXFUQqLkRhb7o3oTyp7hbttCenbcrsg4qmmh4HjM4fHfXExj7raBTFoaJJKt3oR3sUjy4V163rkQLx9pAYERW7r",
    // sk: p2sk3fDwpNx9XcZPfEDYG6SEwkusFXoBWzmU5XdRYQEfhogqg8LWXC
    // msg: "a"
    "p2sigqXoaGbaER7hrC6YHnUXnkFpZgp9qunHAogUQAgFTTUDNyNS765qmHY885zXQk1aFKe1jqSQfhQs3JdGBVpMmKLCLaAntr",
    // sk: p2sk2oSmUaRFjmsEJsN2snjqjpukFgnU2ckU42Zzcrv8ENbdHN7Mo4
    // msg: "a"
    "p2sigumwUwXM3R9LzCcYZ55ezVu98yU5pnVLVuLQ4sBiavZ15CFMsKtDMAjg78BVXUrnJNsv3yKjh9zwZxp9WAHnnbUnxQgZXm"
);

test_b58check!(
    blsig_decode_encode,
    BlsSignature,
    // sk: BLsk27Wo9tVS8XbNDfCD7X9FnQBwZ4o2gQCZxXkJRmdFYoUTvuTu1S
    // msg: "a"
    "BLsigB5MLy2Godk2FSEfWyi1A8XsvgMmZq6siYN7fdTiu5kRapXtrd7Ebit97qinPmF9j5zpPGGoe7Du6JB2Ybpo9839z4E6CSQRNCR3FRqAfWYdoMLz5cTYjmYT1MczxXahrnV8JtZzNF",
    // sk: BLsk2hCntrEFrv1jubGkYN9ofDaZZNFQykDAFwJY8wRQuEAoYo4Gdj
    // msg: "a"
    "BLsig9k3BESpafEKKPiY7WXFCjHNK5zHbHzRrsqxQfqdmj1rpUVyR6PBXU8juUELyMZG8ehhesx4JD3Hh5aPktLFMbNrgEG9fAHM7Kp6GmZiWJWm1PBEpBFtrC487YtG26sTkqimeNpHx1",
    // sk: BLsk1iG7UN2QRpTtnv3PX2puiD4jfLV9nWDXvYyxKJF1s8M7B8TqgT
    // msg: "a"
    "BLsig9it78UbyzKB1NVYF2ryRugjb1AkZKcS7qtkeS4QFh4kfUz5XfJHFmUGUf65DAFFkUPKUXEXif2EfhVxtr5GjYAAQd9uAT6YbwaGbifimmHP3TnbNW4GiT8o9g1YpNbamkNkHTiNTD"
);

test_b58check!(
    nonce_hash_decode_encode,
    NonceHash,
    "nceVxhf9RaBy7Tj2aaYSP3uMsmTTGmFyYSHDMfAGdJatvV5Tjb536",
    "nceVN61EZV8NkdGLKi9EWiRaCkPQLcqpWyitFR4KNq2qgMnvvHWX3",
    "nceURdV3T8vPnEP1wYg5WMM5DLfUHWVKax86C3qxhHN89oEvv7nJb"
);

test_b58check!(
    operation_list_hash_decode_encode,
    OperationListHash,
    "LowJ8CtmSHYnrcLwLEiiUJZLP2g2VX4SyeKFZKZakRmwpkKfZZDw",
    "LoxCxrCgg7HzRQghfhA6z28j6f7qnW6UuJnTvReTSxwgWEEqwHmx",
    "LowP8AvmXNKXVspJBmdNydGZa5Fjqj5HeKhthRViNRF7hGQ4pioX"
);

test_b58check!(
    smart_rollup_hash_decode_encode,
    SmartRollupHash,
    "sr1HCEKvdLEhN4mVjuX81q3krevDBcmkPtJG",
    "sr1Q6U829QvffhFbCJEquiQUoWrKrdyEee2t",
    "sr16ZLFUHjk93mGHEej82p14UMMUji1YzA1T"
);

test_b58check!(
    script_expr_hash_decode_encode,
    ScriptExprHash,
    "expru1UgFJrzS2Z4p1G1Zdoy3Miq7SfwWfeE1EqroAoKRYh4GdVFEe",
    "exprv9Egh1atCNMXboZzYBYZPpBUYZ9Fc6aio4G8QsiVnKZs8rVB7i",
    "expruGvzQh9gYZaisoMa7q28sMuu7qwi5jgUnwU3HZFpoVTxDDmGxu"
);

test_b58check!(
    contract_decode_encode,
    Contract,
    "tz1SUWNMC3hUdBRzzrbTbiuGPH1KFVifTQw7",
    "tz2PbzLDYrPAZS38BteBY7gqtnZfsTqHF2xu",
    "tz3hqqamVC1G22LACFoMgcJeFKZgoGMFSfSn",
    "tz4Uzyxg26DJyM4pc1V2pUvLpdsR5jdyzYsZ",
    "KT1S5cQmS4wXjG7JubRUCWzH3DaU7S2XfeFT",
);

test_b58check!(
    pk_decode_encode,
    PublicKey,
    // sk: edsk4BYt5bFFa7rHeoZSxgbTUJFYJjSynS9tFgFBzjQpRTL4Gku2x2
    "edpkuWbLgKBsLVDE5dn678Y4ogZUjBQtCdh4HebhfJ9CaTR2o6WpFp",
    // sk: spsk236JVFEqgJtsg4EbVeMjcppsumD1CdwNiBnP1YWeDhHubWRh1Z
    "sppk7ZMef32rXEYsxrAE7jjLVqrcbHPRA3ikSSrywzREro52PPKU42B",
    // sk: p2sk3ne2WApaPmU9QiBK7BKgaSi18YB2J7Sv81YMykyFwWaYYyAoHz
    "p2pk674NNbXHqaDT5HcDuLJrR3csgjdLNrq4yMUXD1zMrx4uTcwEPzA",
    // sk: BLsk1wk9JVZKhzsdHExkMR2kAPeZrdtpLaACTMtwxzvavje3n22msQ
    "BLpk1uJ3JLHwYWUrpk6rPmZ4jAjCzbQ3xjkW7HgumJMcT8WRiwTbYdzU9dF4mKK1hP4DaYvvCfZB",
);

test_b58check!(
    pkh_decode_encode,
    PublicKeyHash,
    // sk: edsk4BYt5bFFa7rHeoZSxgbTUJFYJjSynS9tFgFBzjQpRTL4Gku2x2
    "tz1Pta3ShQiC5uZRjfivFUmYQYd4Lai1vJrU",
    // sk: spsk236JVFEqgJtsg4EbVeMjcppsumD1CdwNiBnP1YWeDhHubWRh1Z
    "tz2QwAWxWWyUyPsNyaQsXM6PpbggDA5Tc3im",
    // sk: p2sk3ne2WApaPmU9QiBK7BKgaSi18YB2J7Sv81YMykyFwWaYYyAoHz
    "tz3dvgoUnnXoAP9MDqAwiZwRtvTFHcuDMxTR",
    // sk: BLsk1wk9JVZKhzsdHExkMR2kAPeZrdtpLaACTMtwxzvavje3n22msQ
    "tz4KAEXbRNNbgK2UqYrAsHXPmwFponv1mnXC",
);

test_b58check!(
    sig_decode_encode,
    Signature,
    // sk: edsk4BYt5bFFa7rHeoZSxgbTUJFYJjSynS9tFgFBzjQpRTL4Gku2x2
    // msg: "a"
    "edsigtgNwQE9rwEWL8Jr7AL414yUN1ZvVK6dZrCf5fuXUxn9q8Te2SVbzFcw5VdgKipscVoYAcvFyAnJDB7MRQRswPGKY4DY73h",
    // sk: spsk236JVFEqgJtsg4EbVeMjcppsumD1CdwNiBnP1YWeDhHubWRh1Z
    // msg: "a"
    "spsig1bXDvP4WArPkBc7HeUkLWhk2KXjD28JZHMyVXDkFMiX7o7tjAy8x9caU2MSYJUAp5mhAa9aX3KcSxbsWnnTM965AFsVELH",
    // sk: p2sk3ne2WApaPmU9QiBK7BKgaSi18YB2J7Sv81YMykyFwWaYYyAoHz
    // msg: "a"
    "p2sigVyZHbirqggsswTg872LQZGJhvmeJ4USDMTs61Baqd6UNbwrSwx7W55Z5j6AK3Nw9BV4qcPhenW1mFYsX5etkXpTS9ek75",
    // sk: BLsk1wk9JVZKhzsdHExkMR2kAPeZrdtpLaACTMtwxzvavje3n22msQ
    // msg: "a"
    "BLsigB898bZ9fssKyvZfxCvpmNWZuSSEer2tDgb7GB55KEoYevyUqE7oh9mprT9G4eRFdjKeybHXaWoN2kQGpBJNBssawpCmRuivPoLytj19wUtceFbgDDy2d1XATvt4mE5sHHPGpmP773",
    // sk: edsk4abGREee5mNXXBQ6mm14YMbRpinMHSi7iKJCyou39agACSfnxf
    // msg: "a"
    "sighMHEn46gJGa5DBq3ag7MXEEbgGEntEuKqWVJV6C2JYmLZ2ZzfeM85LwCA4Juyn2VouibrFr2WsgEWMbNZ1sZpXx2yiVn1",
    // sk: spsk36X1Kac5Ez6JZ7dVnfjku1VJMNpe8yJuuNAKMmxx1PKtMBoFrw
    // msg: "a"
    "sigcWjAnrCe5LuNJFZrAt5avZ1vebmjXTugHZUAYsUqCtGmbDd17BqiMnp44hXqdt9wPikbHZfnC7veNRt4nAVZsEt8DRPZd",
    // sk: p2sk35P3PjBAGA7TLjzK9jkSerSj1n9sP2ttLtaQ3HR6Uv71smpFzB
    // msg: "a"
    "sigw87gSwNrAt8DJUG8kFCgiy8PB3rfrRYrHYtcBNhDeiBnrhk4B9MwaJDSb6BXDttvTeTMJkkSK6DP4u44Q336qtb7Fgrif",
);

#[test]
fn decode_invalid_checksum() {
    assert!(
        matches!(
            ContractTz1Hash::from_b58check("tz1XnHxtAwqiJzwNicuU1A1haG2RW5sxJ2Vj"),
            Err(Error::Base58(base58::FromBase58CheckError::InvalidChecksum))
        ),
        "Converting hash with invalid checksum must fail with a Base58(InvalidChecksum) error"
    );
}

#[test]
fn decode_invalid_prefix() {
    assert!(
        matches!(
            ContractTz1Hash::from_b58check("tz2GNQB7rXjNXBX6msePzQ2nBWYUUGutYy5p"),
            Err(Error::Base58(
                base58::FromBase58CheckError::IncorrectBase58Prefix
            ))
        ),
        "Converting hash with invalid prefix must fail with a Base58(IncorrectBase58Prefix) error"
    );
}

#[test]
fn decode_invalid_len() {
    assert!(
        matches!(
            ContractTz1Hash::from_b58check("JTi3L79QVzucqwub3PCXae8unJTjfXbYwFx4UdB"),
            Err(Error::Base58(
                base58::FromBase58CheckError::MismatchedLength {
                    expected: 23,
                    actual: 25
                }
            ))
        ),
        "Converting hash with invalid length must fail with a correct Base58(MismatchedLength) error"
    );
}

#[test]
fn decode_invalid_pkh() {
    assert!(
        matches!(
            PublicKeyHash::from_b58check(
                "edpkuWbLgKBsLVDE5dn678Y4ogZUjBQtCdh4HebhfJ9CaTR2o6WpFp"
            ),
            Err(Error::Base58(base58::FromBase58CheckError::InvalidBase58))
        ),
        "Converting a hash that is not a public key into a public key must fail with a Base58(InvalidBase58) error"
    );
}
