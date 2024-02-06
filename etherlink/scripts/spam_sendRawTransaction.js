const ethers = require('ethers');

let total = 0;
let n = 0;


async function create_transfer(provider, wallet, to, value, nonce, gasPrice, chainId) {
    const transaction = {
        to,
        value,
        nonce,
        chainId,
        gasPrice,
        gasLimit: gasPrice,
    };

    // let gasLimit = (await provider.estimateGas(transaction))._hex;
    // const newTransaction = { ...transaction, gasLimit };

    let raw_transaction = await wallet.signTransaction(transaction);
    return {
        jsonrpc: "2.0",
        method: "eth_sendRawTransaction",
        params: [raw_transaction],
    }
}

async function curl(url, body) {
    try {
        const response = await fetch(url, {
            method: "POST",
            headers: {
                "Content-Type": 'application/json'
            },
            body: JSON.stringify(body)
        });

        if (!response.ok) {
            throw new Error(`HTTP error! Status: ${response.status}`);
        }

        const data = await response.json();
        return data;
    } catch (error) {
        console.error('Error:', error);
    }
}

async function send_transfers(endpoint, transfers) {
    let data = await curl(endpoint, transfers);
    return data.map(response => response.result);
}

async function perf_one_transfer(provider, endpoint, src) {
    let nonce = await provider.getTransactionCount(src.address);
    let gas_price = (await provider.getGasPrice())._hex;
    let chainId = (await provider.getNetwork()).chainId;
    let transfer = await create_transfer(provider, src, src.address, 1, nonce, gas_price, chainId);

    let before = performance.now();
    let hash = (await send_transfers(endpoint, [transfer]))[0];

    while (true) {
        let receipt = await provider.getTransaction(hash);
        if (receipt) {
            let after = performance.now();
            let latency = (after - before) / 1000
            console.log("Transaction", hash, "included in", latency);
            console.log("Receipt:", receipt);
            total += latency;
            n += 1;
            return;
        }
    }
}

async function main() {
    var args = process.argv.slice(2);
    const endpoint = args[0];
    const faucet = args[1];

    const provider = await new ethers.providers.JsonRpcProvider(endpoint);

    let faucet_wallet = new ethers.Wallet(faucet);

    for (let i = 0; i < 5000; i++) {
        await perf_one_transfer(provider, endpoint, faucet_wallet);
    }
    console.log('Average latency: ', total / n);

}

main()
