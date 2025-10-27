// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

import Tezos
import XCTest

class TestRpc: XCTestCase {
    static var allTests = [
        ("testProtocolConstantsUrl", testProtocolConstantsUrl),
        ("testInjectOperationUrl", testInjectOperationUrl),
    ]

    func testProtocolConstantsUrl() {
        let rpcHandler = try! RpcHandler(baseUrl: "http://dummy")
        let url = rpcHandler.buildProtocolConstantsUrl(
            chain: ChainArg.test,
            block: BlockArg.checkpoint(offset: 3)
        )
        XCTAssertEqual(url, "http://dummy/chains/test/blocks/checkpoint+3/context/constants")
    }

    func testInjectOperationUrl() {
        let rpcHandler = try! RpcHandler(baseUrl: "http://dummy")
        let url = rpcHandler.buildInjectOperationUrl()
        XCTAssertEqual(url, "http://dummy/injection/operation")
    }
}
