// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
// SPDX-FileCopyrightText: 2024 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

const ethers = require("ethers");
const process = require("process");

const abi = [
  "function incrementLocalSum(uint iterations) public view returns (uint)",
  "function incrementGlobalSum(uint iterations) public returns (uint)",
];

// Etherlink tezt
const etherlinkTeztConfig = {
  contractAddress: "0xd77420F73B4612a7A99DBA8c2AFd30a1886b0344",
  providerUrl: "http://127.0.0.1:58665",
};

async function simulate(config) {
  const provider = new ethers.JsonRpcProvider(config.providerUrl);
  provider._getConnection().timeout = 1000 * 60 * 5; // 5 minutes
  const contract = new ethers.Contract(config.contractAddress, abi, provider);

  // Simulate the call using eth_call
  try {
    batch = [];
    for (i = 0; i < config.numCalls; i++) {
      const consumeGasTx = contract.interface.encodeFunctionData(
        config.method,
        [config.incrementAmount]
      );
      const transaction = {
        to: config.contractAddress,
        data: consumeGasTx,
      };
      batch.push(provider.call(transaction));
    }
    const startTime = Date.now();
    const _ = await Promise.all(batch);
    const endTime = Date.now();
    const timeTaken = endTime - startTime;
    return timeTaken;
  } catch (error) {
    console.error("Error during simulation:", error);
    return -1;
  }
}

// Benchmark
const benchmarks = [
  { numCalls: 1, incrementAmount: 100, method: "incrementGlobalSum" },
  { numCalls: 10, incrementAmount: 100, method: "incrementGlobalSum" },
  { numCalls: 1, incrementAmount: 10000, method: "incrementGlobalSum" },
  { numCalls: 10, incrementAmount: 5_000, method: "incrementGlobalSum" },
];

function benchmark() {
  benchmarks.forEach(async (bench) => {
    const timeEtherlink = await simulate({
      ...bench,
      ...etherlinkTeztConfig,
    });
    console.log(
      "Run with ",
      bench,
      "Time for Etherlink: ",
      timeEtherlink,
      "ms"
    );
  });
}
benchmark();
