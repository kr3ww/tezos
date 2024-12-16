from locust import HttpUser, task
from json import JSONDecodeError
import json 


######## Const ########

data = "6080604052348015600e575f5ffd5b506101298061001c5f395ff3fe6080604052348015600e575f5ffd5b50600436106030575f3560e01c806360fe47b11460345780636d4ce63c14604c575b5f5ffd5b604a60048036038101906046919060a9565b6066565b005b6052606f565b604051605d919060dc565b60405180910390f35b805f8190555050565b5f5f54905090565b5f5ffd5b5f819050919050565b608b81607b565b81146094575f5ffd5b50565b5f8135905060a3816084565b92915050565b5f6020828403121560bb5760ba6077565b5b5f60c6848285016097565b91505092915050565b60d681607b565b82525050565b5f60208201905060ed5f83018460cf565b9291505056fea26469706673582212206ce9af499e9a944f156e5733b1a6d5fade33ab4ae41d4de0860ec94f93dda58e64736f6c634300081b0033" # Need real data
uncleIndex = "0x0"


######## Const Mainnet ########

# blockNum = "0x49D91D"
# blockHash = "0xbff5447a2296e4d43eb4dcd66319f84c1a0b5d9ef1dc8b8396afef28231432ae"
# uncleIndex = "0x10"

# txHash = "0xb709a5e64679268f8fa7846fd802a75b01c5571fedab7d197656d6adef61d715"

# userAddr = "0x5d66Ec78664F4a0b0929a41270316a6CD4d8BD4b"
# contractAddr = "0xA2cCa359C43839040cF3D230DeB1689AB8db2dac"

# topics = "0x000000000000000000000000a94f5374fce5edbc8e2a8697c15331677e6ebf0b" # Need real topics


###############################


# endpoint mainnet : https://node.mainnet.etherlink.com


with open('etherlink/tezt/tests/locust/config.json', 'r') as file:
    data = json.load(file)

userAddr = data["account_address"]
blockNum = data["block_num"]
blockHash = data["block_hash"]
txHash = data["tx_hash"]
contractAddr = data["contract_address"]
rawTx = data["raw_tx"]


rpc_list = data["rpc_list"]

empty_method = ["eth_coinbase"]


rpc_tuple = {
    "eth_getBalance": [userAddr, "latest"],
    "eth_getBlockByHash": [blockHash, True],
    "eth_getBlockByNumber": [blockNum, True],
    "eth_getBlockTransactionCountByHash": [blockHash],
    "eth_getBlockTransactionCountByNumber": [blockNum],
    "eth_getUncleByBlockHashAndIndex": [blockHash, uncleIndex],
    "eth_getUncleByBlockNumberAndIndex": [blockNum, uncleIndex],
    "eth_getUncleCountByBlockHash": [blockHash],
    "eth_getUncleCountByBlockNumber": [blockNum],
    "eth_getTransactionByHash": [txHash],
    "eth_getTransactionByBlockHashAndIndex": [blockHash, "0x0"],
    "eth_getTransactionByBlockNumberAndIndex": [blockNum, "0x0"],
    "eth_getTransactionCount": [userAddr, "latest"],
    "eth_getTransactionReceipt": [txHash],
    "eth_getCode": [contractAddr, "latest"],
    "eth_getStorageAt": [contractAddr, "0x0", "latest"],
    "eth_getBlockReceipts": ["latest"],
    "web3_sha3": ["0x5610a654"],
    "eth_sendRawTransaction": [rawTx],
    # "eth_getLogs": [{"topics": [topics]}],
    # "debug_traceTransaction": [txHash, {"tracer": "callTracer"}],
    # "debug_traceCall": [{"to": userAddr, "data": data}, "latest"],
    # "eth_call": [{"to":contractAddr, "data": ???}],
    "eth_estimateGas": [{"from":userAddr,"to":userAddr,"value":"0x1"}]
}


def map_f(x):
    if x in rpc_tuple:
        return (x,rpc_tuple[x])
    else:
        return (x,[])
    
def get_all_rpc():
    l = [] 
    for k,v in rpc_tuple.items():
        l.append((k,v))
    return l


rpc_list = list(map(map_f, rpc_list)) if len(rpc_list)>0 else get_all_rpc()


class RPC(HttpUser):
    def make(self, method, params):
        headers = {"Content-Type": "application/json"}
        json = {"jsonrpc":"2.0","method":method,"id":1} if method in empty_method else {"jsonrpc":"2.0","method":method,"params":params,"id":1}
        return self.client.post("/",name=method,headers=headers, json=json, catch_response=True)


    def rpc_request(self, method, params=None):
        """
        Generic function to call any JSON-RPC method.
        """
        if params is None:
            params = []

        with self.make(method, params) as response:
            try:
                response_data = response.json()
                if "result" not in response_data:
                    response.failure(f"Response did not contain 'result' for method {method} : {response_data}")
                else:
                    return response_data["result"]
            except JSONDecodeError:
                response.failure(f"Response for {method} could not be decoded as JSON")
            except Exception as e:
                response.failure(f"Unexpected error for {method}: {str(e)}")
            return None

    @task
    def rpc(self):
        for (rpc,arg) in rpc_list:
            self.rpc_request(rpc,arg)
      

# https://docs.etherlink.com/building-on-etherlink/endpoint-support/


# debug_getBadBlocks	No	
# debug_getRawBlock	No	
# debug_getRawHeader	No	
# debug_getRawReceipts	No	
# debug_getRawTransaction	No	
# engine_exchangeCapabilities	No	
# engine_exchangeTransitionConfigurationV1	No	
# engine_forkchoiceUpdatedV1	No	
# engine_forkchoiceUpdatedV2	No	
# engine_forkchoiceUpdatedV3	No	
# engine_getPayloadBodiesByHashV1	No	
# engine_getPayloadBodiesByHashV2	No	
# engine_getPayloadBodiesByRangeV1	No	
# engine_getPayloadBodiesByRangeV2	No	
# engine_getPayloadV1	No	
# engine_getPayloadV2	No	
# engine_getPayloadV3	No	
# engine_getPayloadV4	No	
# engine_newPayloadV1	No	
# engine_newPayloadV2	No	
# engine_newPayloadV3	No	
# engine_newPayloadV4	No	
# eth_accounts	Yes	This endpoint always returns an empty list because the Etherlink EVM node does not manage any addresses
# eth_blobBaseFee	No	
# eth_blockNumber	Yes	
# eth_call	Yes	Etherlink nodes use the standard Ethereum version of the eth_call endpoint instead of the Geth version; Etherlink does not support the state override set parameter
# eth_chainId	Yes	
# eth_coinbase	Yes	
# eth_createAccessList	No	
# eth_estimateGas	Yes	
# eth_feeHistory	Yes	
# eth_gasPrice	Yes	
# eth_getBalance	Yes	
# eth_getBlockByHash	Yes	
# eth_getBlockByNumber	Yes	
# eth_getBlockReceipts	Yes	
# eth_getBlockTransactionCountByHash	Yes	
# eth_getBlockTransactionCountByNumber	Yes	
# eth_getCode	Yes	
# eth_getFilterChanges	No	
# eth_getFilterLogs	No	
# eth_getLogs	Yes	
# eth_getProof	No	
# eth_getStorageAt	Yes	
# eth_getTransactionByBlockHashAndIndex	Yes	
# eth_getTransactionByBlockNumberAndIndex	Yes	
# eth_getTransactionByHash	Yes	
# eth_getTransactionCount	Yes	
# eth_getTransactionReceipt	Yes	
# eth_getUncleByBlockHashAndIndex	Yes	
# eth_getUncleByBlockNumberAndIndex	Yes	
# eth_getUncleCountByBlockHash	Yes	
# eth_getUncleCountByBlockNumber	Yes	
# eth_hashrate	No	
# eth_maxPriorityFeePerGas	Yes	
# eth_mining	No	
# eth_newBlockFilter	No	
# eth_newFilter	No	
# eth_newPendingTransactionFilter	No	
# eth_protocolVersion	No	
# eth_sendRawTransaction	Yes	
# eth_sendTransaction	No	
# eth_sign	No	
# eth_signTransaction	No	
# eth_syncing	No	
# eth_uninstallFilter	No	
# net_listening	No	
# net_peerCount	No	
# net_version	Yes	
# web3_clientVersion	Yes	
# web3_sha3	Yes


# debug_traceTransaction	Partially	Supported on testnet but not Mainnet
# eth_call	No	Etherlink nodes use the standard Ethereum version of the eth_call endpoint instead of the Geth version
# txpool_content	Partially	Returns the transaction pool on testnet but always returns an empty pool on Mainnet


# ?? 
# provider.getBlock	Yes	
# provider.getTransactionReceipt	Yes	
# provider.getBlockNumber	Yes	
# provider.getBalance	Yes	
# signer.sendTransaction	Yes