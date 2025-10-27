# SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
#
# SPDX-License-Identifier: MIT

from tezos import *


def test_contract_balance_url():
    rpc_handler = RpcHandler("http://dummy")
    url = rpc_handler.build_contract_balance_url(
        chain = ChainArg.MAIN(),
        block = BlockArg.HEAD(offset=1),
        contract = Contract.from_b58check("tz1SUWNMC3hUdBRzzrbTbiuGPH1KFVifTQw7")
    )
    assert url == \
        "http://dummy/chains/main/blocks/head-1/context/contracts/tz1SUWNMC3hUdBRzzrbTbiuGPH1KFVifTQw7/balance"


def test_inject_operation_url():
    rpc_handler = RpcHandler("http://dummy")
    url = rpc_handler.build_inject_operation_url(
        chain = ChainArg.HASH(
            ChainId.from_b58check("NetXk1u5yNm8sZ8"),
        ),
        _async = True,
    )
    assert url == "http://dummy/injection/operation?async&chain=NetXk1u5yNm8sZ8"
