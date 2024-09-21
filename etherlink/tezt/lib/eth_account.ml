(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2023 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(* Permission is hereby granted, free of charge, to any person obtaining a   *)
(* copy of this software and associated documentation files (the "Software"),*)
(* to deal in the Software without restriction, including without limitation *)
(* the rights to use, copy, modify, merge, publish, distribute, sublicense,  *)
(* and/or sell copies of the Software, and to permit persons to whom the     *)
(* Software is furnished to do so, subject to the following conditions:      *)
(*                                                                           *)
(* The above copyright notice and this permission notice shall be included   *)
(* in all copies or substantial portions of the Software.                    *)
(*                                                                           *)
(* THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR*)
(* IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,  *)
(* FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL   *)
(* THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER*)
(* LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING   *)
(* FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER       *)
(* DEALINGS IN THE SOFTWARE.                                                 *)
(*                                                                           *)
(*****************************************************************************)

type t = {address : string; private_key : string}

let bootstrap_accounts =
  [|
    {
      address = "0x3CceABe642c4F9C845A1CcaefF267D9653221af9";
      private_key =
        "0xf19f33c5c4cb8c07bb59a690278aef3cf6d80ada6ec286b44aafce7fe8ccf7cc";
    };
    {
      address = "0xDD0159689297Ad239e389cE17c09E61ab6385e0C";
      private_key =
        "0x370b8dc93877b0683c2733e349900b3e3d3493a6fd5356e067a8db6b30accdb1";
    };
    {
      address = "0xB1971501d90421018572c75baEA6E85C24E9e898";
      private_key =
        "0x6b6d9d8eed5c2708be31b3f373f95f1f3e67073948d6d8548024c1ec7d87424d";
    };
    {
      address = "0x0431D827048126CA01467409b12bb6782b2Bccf7";
      private_key =
        "0xb7ddb2360041e0e912a3d75162b9c66fad23047431b6fe10683d09baf325ff7d";
    };
    {
      address = "0xCc243ebe91015282849AB0148Cd38a04ac29E5ED";
      private_key =
        "0x751c5d6c561baa6ed70674fbd7407b3a8aadb0cb3cc18ed6350977c45e74dffb";
    };
    {
      address = "0x07a6419168675ebbbf6456aF07033D7dA437046e";
      private_key =
        "0xf9a78fd109a32114fd8d88f844e850e219f19a72161f3d3f6bfdfb19739218c2";
    };
    {
      address = "0x92a9AdA47478834f4C3ff3d4B72C4a9FF12306FA";
      private_key =
        "0x75bf1b3cfb9e7165505b93d5d842810f2f0bf40a8289ab9e4577994b3a8e62a3";
    };
    {
      address = "0xb1afc59CFB8EbdD7efB58308821bCF2F41d55AfC";
      private_key =
        "0x358a1e88155d2708464c25608f54c23940321284ea0472982a363488c5200252";
    };
    {
      address = "0x25F3E2751384C12332a73aDd8B516e4bc503eEe3";
      private_key =
        "0x8d1faa456862d43c8032b13c8154e30368347e077035a1346380a6106827d771";
    };
    {
      address = "0x1D3f4034f5Da226da166d41323BBd917fBb7E713";
      private_key =
        "0x26724a2d5c197b9a3b43afbd84d7b7fad1b30d122a510a27fa1eff7504f82762";
    };
    {
      address = "0xe3A67e258F33e4ad217Cf24d135bd9915cE02Be1";
      private_key =
        "0x2fb68ae6e5ced538644b2b3d41186507e7490408f64a1f593f01e7d726aa1259";
    };
    {
      address = "0x21b1Bbca597Eb59a5BF14fA02457401AEF0C08ca";
      private_key =
        "0x7a8ac2307f510beb4ed8289fe187708db4ee0ff47cfbfb151fbec83db3bc8b21";
    };
    {
      address = "0x723Ae772F6AD3a67C831c84d3185027F4a7DB46B";
      private_key =
        "0x173bed04e379e275d1768db59beabfc1646b2ac1bd7c29ab0aaea5f119bfe8a6";
    };
    {
      address = "0xA7c5E7222b35004c689023284E43829BdCab9B04";
      private_key =
        "0x44ccdb0d2fe6ea265b4cb227cee52a679d9ad721d73d36d4bbd4508f5e3fff84";
    };
    {
      address = "0x4f35b9DB7D6a00a87cC157D8D8201d16F01413Aa";
      private_key =
        "0x439528a335b63b5f76c95cf7c7ca5ef1d70b8b82bbdc0fc91345bc117be491f6";
    };
    {
      address = "0x74dA012B1C9A433ce452B88d2204d8bCD6E30251";
      private_key =
        "0x8b925e31f4e1d10e0bda1ea0ca0ab115f09d0f694845570fe6e431716e92b61b";
    };
    {
      address = "0xa6ff7ba35541dd53c3097565a3CFc6AF04674C2f";
      private_key =
        "0xb9bfd1dda6307bdabbf15f645cb4bb4a5a4cc56f7ec54509bba9a7d4d70a177d";
    };
    {
      address = "0x1493C8725611DE4542f99d14F439B9cE7A49b914";
      private_key =
        "0xe1e4ac9e93da0f965778ad8def6b1e476a96c30fb62a3adf16981302ef0ce1a9";
    };
    {
      address = "0x370680D8a6638831751EC22329fFCEB8Bef7f23A";
      private_key =
        "0x22af88815f32abc66d95379950641de3760b95bbf1e355298ab7c8822b496fc9";
    };
    {
      address = "0x7C7295378222E807CF5eD6F530350A1d628557e8";
      private_key =
        "0x633fa9da3291079b7d9cbed9c038be618d60d477e6bdd61ce2cb6c6990752ed0";
    };
    {
      address = "0x6d929c7B9ABf00356Eb2B7F7B44f4dF70cb34c70";
      private_key =
        "0x0eefc535eff3a7735e1113ebac3da6e4b1eaa3450a859e2cb224859df74ef4a1";
    };
    {
      address = "0xF45568c7881EEe3BE5ec5ABB20C8e5654691532f";
      private_key =
        "0x0107009e04e00f270a7bef19797360a4ef399027a41ccc38bb998b71368e659c";
    };
    {
      address = "0x764F39A9b815Db447B43573DDa1823454B93dFAC";
      private_key =
        "0x6f33a6cc7f638ff91aaa14aacd6bd81847c99f58672bb0ee4cfe3790fd6a519e";
    };
    {
      address = "0xb7688B56903638c8d511bb3640095465a4fce964";
      private_key =
        "0xb1c6a33522b75e948e9aafcb9726e2cfc69ee51dc07b16d928d8f8ff17c77d38";
    };
    {
      address = "0x19eE83dffeeB1C3c2Bc6d2195BaCa604790146A8";
      private_key =
        "0x2cfd8404e94440b4ba4d7b8e7d4467812e8281e47686ec79f8773979d5fc16f8";
    };
    {
      address = "0xbA8202177A473b8EC184eAbd245723E200B07481";
      private_key =
        "0xf20aedc653401f1c5786e960c6dcd1322d4459d062ac80513d69d19fe65a5117";
    };
    {
      address = "0x01D968510166a961bA3B80B84A9290C19EEe1d89";
      private_key =
        "0x34ebf1637d8c534d2a30fc6671a1beed68b3a6891337e6dab712d8d68a426f9b";
    };
    {
      address = "0x6Ee6F2d3981530653701f8d21d4855A33FDe169d";
      private_key =
        "0x3c0317259ff73d888452968b80f3b174c98ff8ad2f43196c798a9b8f8b1a7982";
    };
    {
      address = "0xDC64DA1c9334f996D633C7F2B32bF3Cce9351394";
      private_key =
        "0x1123e7fded8b5d70216022a41628efc8dbd4fa1bbb2bf80cb0deb51fb29fbcc4";
    };
    {
      address = "0x240200126adf85E4C02f88ACD94eAa48E336aD0a";
      private_key =
        "0x766f470560db1c92ce56ffc92c0e3642cfc2e5062e7dde2c760b1e7deaac70e3";
    };
    {
      address = "0xdCa44d9431b6651d72C5FFe716bCde2F728b7edF";
      private_key =
        "0xd3e1328d24a74278a5f74f7b734ba8f79b4fd1fd59fff82bcfcb8c67d31722a9";
    };
    {
      address = "0x32de8502aeE97BDb51C7Eb64Ad823Ab516Fd3910";
      private_key =
        "0x254034ebab4af1a5b80c0ba7c91f3afcb072d3623ffbdc4887b4169ec448d4c6";
    };
    {
      address = "0xD12F87b6879081224A34Ea62AD00DA53726E85e8";
      private_key =
        "0x058a29c415b03a7672ffaa48702237dd14650e0ef069f158a6a3ef7657c9e262";
    };
    {
      address = "0x873E214602AE1C2a1a0a4fDa0E2fe6d8770a39fA";
      private_key =
        "0xde29eac19ae7b107d857434d23054c60cb5afe8611e9f8e3487a831a4bd0c552";
    };
    {
      address = "0x97bd4900dCF1D27E0dAE004c4b581E61BCFeeD82";
      private_key =
        "0x7c86ab15c6d9f4c9bb08160d4587c35a97bf1ea5c21092cba77f6dbb8b6db785";
    };
    {
      address = "0xA01DCA3ec8e14dd21dEC251548f89FF31b000D82";
      private_key =
        "0xe350913487706cef2cee1285e447a318a29fa196ff4be32601b4782f80a2388b";
    };
    {
      address = "0xFC8906ba2940b654aa1A8a089670d8EeD3199086";
      private_key =
        "0x439128226b4a6cb344cc0af3f1fbcf73dc6baefd8fa8a281a2b2391449c1ed2d";
    };
    {
      address = "0x58e8E984C95c327e7331DFA00dcA16271D510544";
      private_key =
        "0xf2af6e83231c9f31fb1f8f08f9e8cb56d879e0be4262446c577b482628be639f";
    };
    {
      address = "0xCDd1684EB24582dbacE7744CCf4Cc46eac6b34C5";
      private_key =
        "0xc88d7d61ef551712a6f951626057fc36c50252854ebf2ab1a959710b30a641fd";
    };
    {
      address = "0x96dfA58942b156330C8cFE6b15c538ABf6Be27E3";
      private_key =
        "0x0bf233516b7d53015bd2b00480ca5e36ecd758f5005fb18b258f1dceb8f5de5a";
    };
    {
      address = "0x2C5fccec1A550A6a25bd6338BF944a00E4b24BF8";
      private_key =
        "0xa3469720c61ad6b158bfde6a968f5292b7474e7c6dee1caf399d3d3c7bc4498c";
    };
    {
      address = "0x84de98147fffe79f660f6B40fC7A8dDBfc32A93c";
      private_key =
        "0x7afb63fd7d39114e595988dea5fc82af1071a6a3765caafc059403b5e6db3e6d";
    };
    {
      address = "0x87741A67d65C4dc454Ac23DB915831Cd194AdC17";
      private_key =
        "0x28fbe2e844127df8dbc017884a71e3938b33ad60948f97b6325b6d6a0cbb4338";
    };
    {
      address = "0x8c619249AEd325969F7D8407beD43e1f44896752";
      private_key =
        "0x9e82d77e77f30e40e97275f942c59abf0491a6c13359dd68430d48e665868870";
    };
    {
      address = "0x4fea5C88d7327DfC5c098365132ACc7BCE7D874f";
      private_key =
        "0x2031627fb319eaa7c944b6263093f5ee769e1b6553f7f0f63195aeea8e4d561c";
    };
    {
      address = "0x1bC667e0ac70a7B781CF627673A4a0A374962e32";
      private_key =
        "0x5d6cc05560a70c9fc4536129e439a3a05f9fdcc957c206e1fd61d8fc4fdee7af";
    };
    {
      address = "0xadB6DAF4a363c209C3AC04a0b9C3f6E34c22F245";
      private_key =
        "0x78d17e63921104081d31355da36d1a4331f0e8a5d4fc8eae9661d964032253d3";
    };
    {
      address = "0xb4c3a15936ae285ff138A21B5Bb59a6D8a0de235";
      private_key =
        "0x38c1d772b2452d8ebcb089ee034477c1ee5303c3d3ee735aef5d51f6e4610e19";
    };
    {
      address = "0xbC2c9fF07A745c075d710bb4D7EbFD632da598e5";
      private_key =
        "0xcbe273daeae321a98f8e9c63fd45a02c749ef271f27cbe7e7a8f953946870fb0";
    };
    {
      address = "0x82F18952F0F5b997320dCF33c0D50eFfb2212996";
      private_key =
        "0x3c073b366238008f700770f0c5abdc7c6c5ec6e0279cfa5ea916157fb1459b6d";
    };
    {
      address = "0x633480084DbD913B0c52F998F07f2A9F6AE6d77b";
      private_key =
        "0xb02f861d6ba381588ba9a1e63a3ec88426060f1e5c08bb38de31413a7fbcb2b2";
    };
    {
      address = "0x4e5f514661f8794354359Aa94f457412e99D800a";
      private_key =
        "0xf02cb941275dc86a9f904ad94320e21135fc52d1aaa163a5cd6aa85429239179";
    };
    {
      address = "0x7247a205f731886269956059dD186c439B45D5F6";
      private_key =
        "0x525467098ffa067ee55262f7d421c062d97e58b6b78a227c8f5fd4e1de758a96";
    };
    {
      address = "0x7916eeEF003F30bE26a52402Cf3bb3Efe05d8902";
      private_key =
        "0xfc95b81798c390906a2e1ac974e0a7d003cc33c12f1ec144967da3a4eb812343";
    };
    {
      address = "0xcfF6C75ECdD5E154BB8F4cc6BD0832260ffbF4bF";
      private_key =
        "0x65c5c21cc52292f9a01b49d8688ab2901b2eaaf6f7947479569bffc02562a52f";
    };
    {
      address = "0xe018a54B077C7c31A1610a39f0884aACA45afE36";
      private_key =
        "0x31476fb4860e4ac9a8fbcdf85c602c23d667730af086a468b5df8b6e00a491b3";
    };
    {
      address = "0x1eC99850C4b23E97f4614FA3149B4cea0eB6d4F9";
      private_key =
        "0x09cf6a27e9a7c4c9185ecb0fc28c3af14396818c2f75dcc9638de972316b4dea";
    };
    {
      address = "0xe7a2a1c6db40fFc80cD531334BA4905D5dE7047B";
      private_key =
        "0x89aaa7d4eb19b8350bf5b2bc4859f392c52b3009f8d49a07de71a73623b26d20";
    };
    {
      address = "0x66D542e7Cf0552404Fe44a6A4507Daa9900008ae";
      private_key =
        "0x3e8c46452d4e4d24c19503ab781b71e93628ef4bb5f45e4c79849cb9ac669b95";
    };
    {
      address = "0x5C8bb766731a1CD59D447783fAFfd39B7C3331F6";
      private_key =
        "0x96eb57083bdca3f2e91137bcc25185032230251e93f003d15246f1eea7ddf416";
    };
    {
      address = "0x2B4ACbd78507A86f0a33B7CC3174Adcc0c0341fd";
      private_key =
        "0x9993db60c4681bd309b4b4ed7cfed189957f0dd9f8250b850733ddcffb3199df";
    };
    {
      address = "0x4A7e4C589c1f1BC714dab9309a25d8bD9Ac1c7a8";
      private_key =
        "0x6e4e0f8df978917ab14c30fd528d6c24d2653b30e95f88a169f3211e94ae8c7e";
    };
    {
      address = "0x5a192371BB218769830AAeF767948642e1FF6b63";
      private_key =
        "0x26159658083cd31dbea41e0d7b386a547268b3653becb89ad1695d0f73f9a2bb";
    };
    {
      address = "0x82eE3E2908A8eA68574cf12520413fe321566287";
      private_key =
        "0xc946d9ba3c9a73f534bb0fe7645bb363922a7b86d15eecfec7497d4dc3905c77";
    };
    {
      address = "0x608c7d202b1C64cFBE8858F2a09f4F8b06A04D19";
      private_key =
        "0xdc4a25b62328764f08e97f8d7e00f574d3de607fcec41279d69ee666f3809dd8";
    };
    {
      address = "0x3A5b3a4b0d2EA5A605ec39350d569bf6dA592A02";
      private_key =
        "0x7bc7213ffa1fdad2b82aec443353540759c90eabb866cbcadaa79b1e337c648a";
    };
    {
      address = "0xDe165bfE887A989BbF239033664a4f38C169Ab2c";
      private_key =
        "0xb8b33f5e27df9aa5c74a044f4dd7e12eb91d029ee420940d8a3372644a93323c";
    };
    {
      address = "0x78f33fBbBae67c2882069507d22941bCcd30e600";
      private_key =
        "0x7efcaf2e8ef368173c069ff6ea691cd8b8b2b46f3fc94d16eeb9e3cc8fc51e0d";
    };
    {
      address = "0xdfe418583B6338e1Dab47aA109C1a8663384aE19";
      private_key =
        "0x743f63096babbbda14b9c13dfd0a7a1a6f5f32004692dfe5afdf3a77c6dcba9a";
    };
    {
      address = "0x4d1ae0b94F2F8b1DdBB387816F6C349B803ED0ba";
      private_key =
        "0xfa74494dd92dccd90be69ad4af277b70f75ac02741bcddc4086ca8f1163b2582";
    };
    {
      address = "0x214500aD15d2B4c3728E6d53EDa41Fa13474AD1E";
      private_key =
        "0x7699f4524b1b4eef8b0eb02d276ed88d6344262a2def8868524d8c227c73b9a3";
    };
    {
      address = "0x024e1CC12f7Fe398AF1ebB056814088A9b8678E4";
      private_key =
        "0x73347913405b346c40499b015b1c248a30878f121ae6e40080e21017a4a2ae3b";
    };
    {
      address = "0xA124027610768B7f74CCDa8eAAFe37fbD10588a4";
      private_key =
        "0x69d817ee0ea4770a27f075d3c422551226c9f309f9f946449be1d6c4481974ff";
    };
    {
      address = "0x5D7DCa7D602B2FD5cB40184B792B1e5BD7251dB8";
      private_key =
        "0x4bf70e4d43fe50957b5221bcfb426406c5f4f3a6bcd9b6ba6d9778c065e5d7c7";
    };
    {
      address = "0x3cE422D83E6F35D92b65f0a1C218FCcB004D0215";
      private_key =
        "0xe66aecd668d7d8d3f858eabf301635076e776409d9015c245a9f136279802bf3";
    };
    {
      address = "0xF3CB342Fd6fd7C1964DAaEbBA23C13F9Eb01c8A1";
      private_key =
        "0x8dbe87e91944c3b4471f613acdea6164b89052614a32cf3a51fb8dfca5e46fa7";
    };
    {
      address = "0x88EEDB83a7B9ae571e1682f144A1D6F4920F3296";
      private_key =
        "0x66dfae3bb7a6735a539acd981de4f700530553b8e025a2570cd21dbf78ceb8e2";
    };
    {
      address = "0xeC33014ECdaC95b1e0a10C7621F03BADb3Eb106d";
      private_key =
        "0xffc97c6687a14a91e01995c585ea5470d432d423eee2b699393a570014532a08";
    };
    {
      address = "0x963992eb7C2a3E88bA390046a448Db8DEACC940D";
      private_key =
        "0x54f572b89b65578be6f288876cb79736407dd5d500dc55b94c4b13226ceb5aac";
    };
    {
      address = "0xf79cdc6Bd2F1c6c290dAc6052930ACA849494986";
      private_key =
        "0xe8ce777417449881f43510299183998534c90849498c6394ef9c23e15d81a401";
    };
    {
      address = "0xE03C1a85848518a9A5cEbAf881789977b8Bf9C97";
      private_key =
        "0x8146c76892c2d9e6a9952b6a7599ef0439b2c02dbafa9ecb6e3d9a9864e1f6cc";
    };
    {
      address = "0xb29E337CDF3881F3a096BA4D3139276269571cF0";
      private_key =
        "0x3409a32c35d6a6b6eb59cbbaaa1d1d710ee33b69bc32824c11ba3b997a0f80a9";
    };
    {
      address = "0x949731c3B0Fb0e5de9Ca247483a6cECa87412935";
      private_key =
        "0x47827f0bb904555f7ae78c65e0357ad51403308528f911937349705871114a94";
    };
    {
      address = "0xaF65c67d42724fc7DC98Bb7612f603F861501860";
      private_key =
        "0x040dbbb3a7230238141fef858307b9bd8625c7e63d8666a814b838d65befca63";
    };
    {
      address = "0x464Ccb76d8542af1ed41365FD97f02DE31464c0f";
      private_key =
        "0x28d197e277160d4e031a5788d122d48120acb120b9031fe6941f4dc25ec8a473";
    };
    {
      address = "0x06820de663e7a2BF5CF071B8A8f734961F1Bfc14";
      private_key =
        "0xea2f4b654187ac02027b1e0d6f02d58ebc5e11fc9907748054473f3de9d1c41d";
    };
    {
      address = "0x39C914742bB061beE872Dc02459f5B018668c12d";
      private_key =
        "0xb9b5129b83a379d167069696c14181ebd3eeb726141ad527e1bd9bd001cd73a4";
    };
    {
      address = "0x93A35EA5a5b3Df23844A3efFF76a976990EbD358";
      private_key =
        "0xd2b24397599e3abcd621b541630ee827ac9be69f7e5c01428179a1425e2baffa";
    };
    {
      address = "0x55D4323bb8E1029Bf1293D136CE403fcAC3DEe48";
      private_key =
        "0xe5884088897b73eb59c0b7bc3b8bba59e478d0f5efc541b5996aed5b16839a52";
    };
    {
      address = "0xce271b7B51e6D8Ac5aE8C6d2280174D494Ae7454";
      private_key =
        "0x1ff271bedf9c1b4051226b749111ec5e05eec0d39732dd93304d446d5dea1c89";
    };
    {
      address = "0xa7B76C68235182AA9699D15ad2010D50e8Df9402";
      private_key =
        "0xacb5ae2b46432d9fe967d4bbf6cee81480bab566d8622a2e2bef077a81e795bf";
    };
    {
      address = "0x24D318408Bee938D9EDdC4FE354aA7694650a376";
      private_key =
        "0xdda13564a78cfc770ab76c1f5430f0d16cdf43f6a3b3747c281592448512c46c";
    };
    {
      address = "0xb293E175df6CEcbFa4615ff3F67e53C58147163e";
      private_key =
        "0x990e4c6d9f702d1727aedbdd3a455783f1022c1474870e9ce5a5d0bf49da9b3b";
    };
    {
      address = "0xE312FBebC3e0c4a9384676653a9a41774Ee17348";
      private_key =
        "0xd44b96cbc9c247925d633b3b7d89e35f7e120cff2f44bb65d39730977f69252d";
    };
    {
      address = "0xe105bF9283FF316363af7C0d551C3C1419c78659";
      private_key =
        "0x4145f5baad7f723f172c4cccbf99e8adf5c34b18bf34dbf4f1eaef2a344345c5";
    };
    {
      address = "0x9590e3C3e4eA43C7D4307011e1FbEf2111489D9b";
      private_key =
        "0xd0daf96a48686ee1532f0577761102ea8e20864dfd364440e3624acd6d2efa27";
    };
    {
      address = "0x78E8D1DBFB85D41CC8bD22449f381E9A3fe0124f";
      private_key =
        "0xfce07b5e34d0360e018059727df64a95bde4138e6ec93b176896cb3138ff8b8d";
    };
    {
      address = "0x6Fee7Ee6821A6d69F98b11E252305960C30Fa04B";
      private_key =
        "0x670b7fb583a7e5b9ab8869410636ca9fac4f5b0a050c4559a10cba79d7db4d0a";
    };
    {
      address = "0x73e04286089EAFcb38AE52eA8ad9EA37F660fa63";
      private_key =
        "0xd57dca5b33033e7ab5cdda1200fd181cdc5e1541c8c55d6aa0b7ac2730910d26";
    };
    {
      address = "0xf48Ad2b2DF9F8ac6DAB20aF948be4c7f259d618E";
      private_key =
        "0x895948ab2c87a362be503b8b2d967a1dcc5251808610da73cf20c4cd3f14e941";
    };
    {
      address = "0xDa4cF8885de8d22d03C6E5ebCc60eE34231D382b";
      private_key =
        "0x2c8f7743bd2b238952d7d30905f2b42761429b98f0bd01f0131a548b117629d3";
    };
    {
      address = "0xA3B7Ca876b5482f014E489e2cE5AFe4a830394bc";
      private_key =
        "0x50abf3403bbd42424a55dde35bd7cc97aeb88aee96fcb09128ba2c61b676dd6d";
    };
    {
      address = "0xB6C99745D3453709EbCE46E072c3BD823d1fd5fA";
      private_key =
        "0xa63ab30009be3bb2f892d59029666d00dc9ec97ec3d644c37a0eff6697391801";
    };
    {
      address = "0x70C6f2e53f8Bb92B4cFEfe22c485692b95d5f0dA";
      private_key =
        "0xd629df0cdac85c20d8fcf05d731c983f3b745bb2a6d708d3485c7af94f31516b";
    };
    {
      address = "0xF5FE21D26a80795CC96b7A049054379d5F7BAC66";
      private_key =
        "0x0f1e4ce38bdc39ada86c28a7fd0b9bc86ad628ac2c33a654d4d7445cd03cef58";
    };
    {
      address = "0x47DF86DCbaC6999DF605b2893A38e706B9e9BD4b";
      private_key =
        "0x8cf6028e620e8f3d87e34d3c9d21294879f650540b0b3a24a07d7c1b56829161";
    };
    {
      address = "0xD1c0Ae442FF2091849FB115bf432a84cA03C9A86";
      private_key =
        "0xa28780b54f6e75431b3ad0b7a351f8b9b2a7a7764cc2f981789a7ff9df568fff";
    };
    {
      address = "0x3Cc396c69889CBC61e8b8f587EcF9EC6803dE581";
      private_key =
        "0x49c9c120f1e60919abfb3d58ff4b4b9854e2c342b6e5e45ce782f1ec6ac896ac";
    };
    {
      address = "0x23430F4B843B52A8895E02ed8387939686bE4d88";
      private_key =
        "0xdcd066d3ea745b526f9020d303aac8b5ced3883657a2142bacc4e2d9aa86cf4c";
    };
    {
      address = "0xa44bAf2418E0835B234745eb8Ea934Acb3ff0Cc4";
      private_key =
        "0xcc579cfc8245b8f64511cd44e699d4855d21925e4d85f14f6b5dfc465acefaba";
    };
    {
      address = "0x0D4c36bF3F3de9C6b9b906DEA038Df66AC839616";
      private_key =
        "0xb18c3a8410894cfb1ca8abf9dbe505d4c56d91695ffccc8e390edd6f0ad73568";
    };
    {
      address = "0x0e830AD4Bb0798057e9b4Ba830e0b70125bd9165";
      private_key =
        "0xa072cbe382e8177af2c150f704647319c42071d2bf1886182e24745e59e3a8aa";
    };
    {
      address = "0xCD8317DAc37Fbc36686Fe9cA90235874f46983D1";
      private_key =
        "0x1eee23b5d07517c46e4e8b2c61bfdf44a111e76da68c9a6a193f95819a0d263b";
    };
    {
      address = "0x6277A5bB00AA26476890FB82f904beaC7BC5E6D5";
      private_key =
        "0xb29ab591c93d615e36ff2c6d229501a76d4c293f3f6ab585b0191b2f21169e57";
    };
    {
      address = "0x9dF1c54d5a8B1A708E4EA580c3b3e615075c25C6";
      private_key =
        "0x6faf4df8dd86eed68c8a16b67c481ae62e7a8c3e5651cae732fa7fa0b80c5a28";
    };
    {
      address = "0xc083A8Dae39920ca9D702aBD084c81F2AE13fFA9";
      private_key =
        "0xbabb121731bb2f826090c61791f457668e5330adf925d9441cbbd8fd4449ccae";
    };
    {
      address = "0x0eDAd3E063284b830f4f81902E4237636b622416";
      private_key =
        "0x50e56780f8857b89992c78dbdf56fe35a8f5250fda9433c4b2572e96b30a044f";
    };
    {
      address = "0x8905b97294E4F000d6D4De88818494efa5f3f38c";
      private_key =
        "0x0f0112e10116e5b45acdedc06f4c521c688fff07fe1b7591d90ece02b9b09342";
    };
    {
      address = "0x8264a02ee005Cb862c18D375432cc5B4746cC653";
      private_key =
        "0xc3d4e0c817f4201038e2cdf56e27b6d6e30bd6e3297f61fa61923514b9e128f9";
    };
    {
      address = "0xB347569E94c827e33cD7301c2207d0Aac31D3A4E";
      private_key =
        "0x9472906b3f695dfff79be3c5e63f9f6fa712979e4afeb89e8d17e6844da841cd";
    };
    {
      address = "0x2A2754BeFEf513B5FfF56e8d744a34e828b471A7";
      private_key =
        "0x3e2e0b9abde47c48bd038876d47c85833b90a2cdf922914d4805e32871071c5a";
    };
    {
      address = "0x792D8Fe5b57cff259bD91B33CD2038bfE943a8eD";
      private_key =
        "0x45d743675a19ab443be16aa6c5b90cb76313497aefee09e2415726e5f17c48f3";
    };
    {
      address = "0xe4da8b13EB876AdFEE1087A4fc74a316C45CF39F";
      private_key =
        "0x06bbe592bc8c7e3938794dcbe7f5bbc4825dba9fd52772cb43b81edcf7a62642";
    };
    {
      address = "0x8dffd3dD85d051CaD822D54b6B3ec38a1C96fAB8";
      private_key =
        "0xd52fc10835f16a79413ffb8b6e6a19ecf759948469eacc7d9939d4706416d19a";
    };
    {
      address = "0x28650A9ceaB8B55c178a501eBCab29c7b8288fb0";
      private_key =
        "0x2725fe07c69440c547113265655cc95f3c5d3304cac063fa4b4269a96eb2dfd4";
    };
    {
      address = "0x52d22A017e038120d0B58db9705Ec970dcD19C39";
      private_key =
        "0xaf848cc7f6a36e3f4a3412498d3d2b44c109dfc849e4e9062ee5127f4f308849";
    };
    {
      address = "0x7935cbE34D06ea1388d2fB6536aEaC0b07D2A542";
      private_key =
        "0xa57e64f8852985c3f4443aefb538aa70c9ae10fb567e8e73ffabf75cf6170cff";
    };
    {
      address = "0xfa84149f3C071Ec412e4b38144A2F4783a5f5641";
      private_key =
        "0x3d1fe4224362134b565b582a3503b5760ff36c13ef705f08e613a84912f64786";
    };
    {
      address = "0x49B2A152f5f7435529FDF771FfBc99Ba79E277D8";
      private_key =
        "0x12af89d35f384b7d50aa46cdbcdefb14fd5e8a089e32c4ce55be1ef0d3834edc";
    };
    {
      address = "0xABAF30aecA2918FF5CecB30cFE9A8eFE91ace244";
      private_key =
        "0xd7e599daeb87a3595390c58bd73bf7d3d9d6c11ef647c373a19649f228ee2c6a";
    };
    {
      address = "0x5D6bE413b1d89A7C03b4f9C990e277fe883FD1e2";
      private_key =
        "0x59df70ee1bfb876f5c794367a13153e05a15b7aaefbb84d7d0df54ca17ec4ac4";
    };
    {
      address = "0x3d82D22FC96dd097c7232053eFE4249C9b68B9d8";
      private_key =
        "0xdc2171120ae4d6dd02ed3c8e9d31f148de47491095cc2bbb70e7af3d3c9f6837";
    };
    {
      address = "0x4EfC03d22720a27Db5948682a793c3a7Eb6F91FD";
      private_key =
        "0xeb49c50e2f570daeaaa911b3c72c9f99c4fbba57a9519d92d12b7e81fc6a7a8a";
    };
    {
      address = "0xdD5f027e01813146721909b5aA6eEd69542E2dED";
      private_key =
        "0x8cedc086f2f080928856b00161d72653207a1f3a26ce58365c9dd45077c70a5b";
    };
    {
      address = "0x422D47C68614eDB90E84EDDc2953DB003F7691b5";
      private_key =
        "0xcce205c6af60d3e16ce9c2b4fac10271079dff91743d4e0d11e477c1d989c252";
    };
    {
      address = "0xbFFfdD38355B82A6cb42abff788AD4CcCB535A3C";
      private_key =
        "0x207f45b29e067ebafd9c9878bfb6e0e122f4e4449bf7a6fc34474373bc3d2755";
    };
    {
      address = "0x001e22c92cB07Be2751b328B2dA03Fa41C3CF4F4";
      private_key =
        "0x014e11a4829e6522ad67ecb473b727c913dd7ebeffd14db1abbd67fd7a9bd1bb";
    };
    (*
    {
      address = "0x92153d096dD868d6d9af177C08EF3F51130cc49a";
      private_key =
        "0x37d54b0c1e54736292057763ee6bd8c57f90ca66a8205d55488328272366843f";
    };*)
  |]
(*  |> fun a -> Array.sub a 0 2*)

let lots_of_address =
  [
    "301afc6e83c68958d06c2b8f463401bf1f7b972c";
    "213318651bd0b5293c6b466c31f3c76b5e83c9b0";
    "1c270c130ca45251e53ceb6093f290b7e06301d4";
    "d94f89c4bd3d0267d758ffd0cb5ea53063f90ef3";
    "8d8dfef57911ffca4c2cda0db5b77e75582772c1";
    "09fa10accd0a41845701fe7ad62743915bf64e4d";
    "229a124bb5d0874bf29cffcd84cfa473e77dd0a7";
    "1b110f473be3f9da0493ba8ed5c83cbd96e0cb5b";
    "2cc2cbef4607227ccd4250d94305fbc1c3f246ef";
    "f73d8e4c5d32c63c877be6cb0cbd3c35a1361638";
    "13d693a4688c597825ce7df0b010dc1bab2b4b54";
    "cec75bebf6221d8f11afd3d6c9f8c522bab715b2";
    "a7bc5da2f3bfabcec59a7e991c5500d55e5b99bd";
    "7f5065da45c62372a137f140a4162be05ff8b389";
    "e09d3a03059b5b5da66493a8d96f4a0f6d48b9a4";
    "5bcfb6baa795d473c8da521d0b8219d14fe3babe";
    "eb202b24d50efab6909f0b72819320539b81dd99";
    "47d5a8ed45293c5ed5bc7826d4b7512c74e85e47";
    "1682bc3e9118bf8506825036c5206281bdbaa178";
    "14abb293a07c3272badd1034c29bf0c9e003bc37";
    "9846d52d6607c35aa57944520c8df0c478cd8d79";
    "a44b60e164216740da722fdf3170bfd3de9ca1a5";
    "d3f6b468f3d3f4580e008f8b329823277feb4b5b";
    "f7f61f3cf229fd2fae6ed88dc89eef872c3a0993";
    "8faa26b274eea75be701915c928a3ed18727d242";
    "88bfdc773756d4bbcb3bf10b0898a73ebfa40c71";
    "f2a0da8dde2aa5658a4879184cdf9392434ce699";
    "99cd785d2c81d7c42b794d994f6551c11b9af221";
    "cc0113c46be7f15b0d100725dc48180f1b8f7238";
    "0475a951eebd9145bad9cb1d690300f2b55507b4";
    "5c760672af0de37354ccf0955c95636520e9f69a";
    "f8804a0c4028d8b50705a434265d5d9eb03c7079";
    "d8ec530a20439e6deb4c9eeaf2af3c5c6d042b80";
    "327ab84e83a6bca69345390d5b76d44e50bf43f7";
    "449de790f27ef46366344f444f32b9c491c232fb";
    "a208a8a82fb30ba10d7e72688e58608d5f82b8bb";
    "9bcd1d1d2f5b85786dfbb10371b7d650bdfde7ff";
    "f86e2d22a55a064ed85be99300fbdf8371c73364";
    "0fa7e3a6698c2ebb24f164c4f32b8efd660d4015";
    "305c6e74fff02dc274abc52fc95ef7056395b6e6";
    "c661da960de1dab4791343b74c345c81973c4c31";
    "21e8551c52324f522889e7e1b05f59e4f26a6d43";
    "00f5f99b30961c43d3095c5194ff5db66217645e";
    "3c4de268122ff617a86c736afb4be603ec4d0726";
    "4180a135014c4cb4119abca91f15bec2f21e7306";
    "0c35ff82a806dfc486e53f91511f1b4d5c6530db";
    "4f2093b4350493ab9f2c63ec3c4a50686f97f0c4";
    "f02324465e2d4822e35e523b7531d62ff459ed3f";
    "844206dd3f557a106b4bad0d1d0121d66d74dabe";
    "29758e1d906e329de26f7ef2f3838dd5a5e00531";
    "4320cbd2f35023aa7bb2feb68140428c50b213a4";
    "33eaf72a1c00b63885ea550be1c018141b63628e";
    "0340a36110f8dd87151689857c08b2d417620699";
    "fe68688766eb1234a93fdeefd6558206dabb10cd";
    "9045be24842b67b1b50cd8aafc9afd1596029266";
    "65587d29a141785eb02e5816c5d77d87be449e0f";
    "44b25896128722e16b8c858c169ad276b2c1c9af";
    "fa472372d8dfec026b496dc50eb7e5ef113b35f9";
    "2ca146d54b82f60a53d6f37eb9eb26ef556e0f7a";
    "542ba2e5b57d6cd21362d138583734b8a25d238f";
    "476ed16dbc0891ef7bd7389f969a741437c61ec1";
    "20b837ba21c115c15f3f144133f903e9ece97a4b";
    "7272a5214edff56a8379edfdb576dbdd2309374d";
    "8f0cb0b426b8b641419d05b0fb9bf884876990f7";
    "8f6f54ce7bb9c42540f51c825cfbdb85c7aa54f4";
    "6a7e0ec7fe1ff04326cf8b1d41863542e97ef30f";
    "0b729793937dbbe97df3c84ca32454228edeaa15";
    "00f83f3d387aa9b8f876e00a4fb3ab228d41b485";
    "d821e699092677578166040b2bc067b71fa7a31e";
    "dd5f9ce793b15606b4458b3caaba2de5951366f5";
    "401b2a577b3379e9ede0f7920ff40ba0671a98e5";
    "0b5f45167fc1d16d86f467d27dcd11f168bd5233";
    "1c9798a8ab619e8d4f5a8d04938449ddcce3467e";
    "29ac7d82f8ec936cc265f5a6386502468e6702dd";
    "422c4df728595d202a3e82062e5c306a7182118f";
    "7ddc1e9634d552e1f8bbecd3593036889580b0fd";
    "521711f20907fe56a879231309f1b1bf0264fda7";
    "ba61e88aba341555b2f22729d8e107b77d91735c";
    "498afd4b7c4eed77eb43bb1b1f03b1a04fb1fbf7";
    "6fb29a1a560eac931678574a998e5a963895dfc9";
    "af21fb8d6e68a1b6c8174bc367555288beb8ae0f";
    "b0d9765498e0297d6cd5247da7e80cd80a806bcb";
    "14dccd4abc3932802471edbb442e859e2faa216c";
    "fdc81da68c820ff7af3cc44a0fcfde2beacf183c";
    "89ee9f3c488c303a8c7115dfa3c54fd4ef5ddd19";
    "8cf3dbb64aac7c9f88f6c123b277296c703f0d95";
    "56f024aad2c446562ac3615243d0449646a308b7";
    "b68bdb767831abcdf2125a07ed7ef102d0668604";
    "6b8667efa1a49975c357a83a2780035fde1c00b2";
    "879f14ad56d6acc54fdc57db411ecc3ee8c02d54";
    "87b9362b651b335c5f88ecbc0c4051f59bcd1920";
    "01d407a9f9d3bf5fe0ffa0da5482778a0255c6e0";
    "e50898d9b50711635bedcd26db0bda21a2cf60b0";
    "419809db97ac07e19b42e6457e8903d154bc1e75";
    "ce6024258e3174cc65b0e7846cc320299e97948b";
    "793133c3310a95219259973c34bd5f763dedf23b";
    "a4ae88c92f3fc0149a500b0ecb05c2c34dfa2bc5";
    "915d1e68dbde5e74f05b9ea30d6b3fb685a09dcc";
    "e99ed5b90020575a9bda90e48f56c824a9bb079b";
    "c8c2d559b31e5022d1fe63cbc35361b6ed9acc52";
  ]

let more_accounts =
  JSON.parse_file
    "/Users/mi/workspace/functori/tezos/tezos-git/etherlink/tezt/lib/accounts.json"
  |> JSON.as_list
  |> List.map (fun json ->
         let address = JSON.(get "address" json |> as_string) in
         let private_key = JSON.(get "private_key" json |> as_string) in
         {address; private_key})
  |> Array.of_list
  |> fun a -> Array.sub a 0 6000
