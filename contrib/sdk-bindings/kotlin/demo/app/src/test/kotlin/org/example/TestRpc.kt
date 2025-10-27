/* SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
 *
 * SPDX-License-Identifier: MIT
 */

package org.example.tezos

import kotlin.test.Test
import kotlin.test.assertEquals

class RpcTest {
    @Test fun testChainIdUrl() {
        val rpcHandler = RpcHandler("http://dummy")
        val url =
            rpcHandler.buildChainIdUrl(
                ChainArg.Hash(ChainId.fromB58check("NetXk1u5yNm8sZ8")),
            )
        assertEquals(url, "http://dummy/chains/NetXk1u5yNm8sZ8/chain_id")
    }

    @Test fun testSimulateOperationUrl() {
        val rpcHandler = RpcHandler("http://dummy")
        val url =
            rpcHandler.buildSimulateOperationUrl(
                ChainArg.Test,
                BlockArg.Level(100U, offset = 0),
                version = 1U,
            )
        assertEquals(url, "http://dummy/chains/test/blocks/100/helpers/scripts/simulate_operation?version=1")
    }
}
