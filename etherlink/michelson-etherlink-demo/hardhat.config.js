require("@nomicfoundation/hardhat-toolbox");
const fs = require("fs");
const path = require("path");

/** @type import('hardhat/config').HardhatUserConfig */
module.exports = {
  solidity: "0.8.26",
  networks: {
    michelsonEtherlink: {
      url: "http://127.0.0.1:8545",
      accounts: ["7d37e3b3e4764136868ac3cb432dd5e38e4d6c8c0cd05ec15fd1302f811806c5"],
    }
  },
};

task("accounts", "Prints the list of accounts", async (taskArgs, hre) => {
  const accounts = await hre.ethers.getSigners();

  for (const account of accounts) {
    console.log(account.address);
  }
});

task("call-deployer", "Calls the deployer precompiled contract")
  .addParam("file", "The path to the file containing the contract to be deployed source code")
  .addParam("storage", "The initial storage of the deployed contract")
  .setAction(async (taskArgs, hre) => {
    const { file, storage } = taskArgs;

  // Read the file contents
  const code = fs.readFileSync(path.resolve(file), "utf8");

  // Convert strings to bytes
  const code_bytes = hre.ethers.utils.toUtf8Bytes(code);
  const storage_bytes = hre.ethers.utils.toUtf8Bytes(storage);

  // Compute the length of byte arrays
  const code_length = hre.ethers.utils.zeroPad(hre.ethers.utils.arrayify(code_bytes.length), 4);
  const storage_length = hre.ethers.utils.zeroPad(hre.ethers.utils.arrayify(storage_bytes.length), 4);

  // Concatenate lxb, xb, lyb, and yb
  const data = hre.ethers.utils.concat([code_length, code_bytes, storage_length, storage_bytes]);

  // Connect to the Ethereum network (using Hardhat network as example)
  const provider = new hre.ethers.providers.JsonRpcProvider("http://127.0.0.1:8545");

  // Define the deployer precompiled contract address
  const deployerAddress = "0xff00000000000000000000000000000000000002";

  // Prepare the transaction
  const tx = {
    to: deployerAddress,
    data: data
  };

  // Call the precompiled contract
  try {
    const result = await provider.call(tx);
    console.log("Deployer result:", hre.ethers.utils.hexlify(result));
  } catch (error) {
    console.error("Error calling deployer:", error);
  }
});

task("get-michelson-storage", "Gets the storage of a michelson contract")
  .addParam("address", "The contract address")
  .setAction(async (taskArgs, hre) => {
    const { address } = taskArgs;

    const storage_retriever_address = "0xff00000000000000000000000000000000000003";

    const array_address = hre.ethers.utils.arrayify(address);

    console.log("Byte representation of the address:", array_address);

    const tx = {
      to: storage_retriever_address,
      data: array_address
    };

    const provider = new hre.ethers.providers.JsonRpcProvider("http://127.0.0.1:8545");

    try {
      const result = await provider.call(tx);
      console.log("Storage result:", hre.ethers.utils.hexlify(result));
    } catch (error) {
      console.error("Error getting storage:", error);
    }
  });
// task("inspect-contract", "Displays all public variables and functions of a contract")
//   .addParam("address", "The contract address")
//   .addParam("name", "The contract name")
//   .setAction(async ({ address, contract }, hre) => {
//     const ethers = hre.ethers;

//     // Compile the contracts and get the ABI
//     await hre.run('compile');

//     const contractFactory = await ethers.getContractFactory(contract);
//     const contractInstance = contractFactory.attach(address);

//     // Get contract ABI
//     const abi = contractFactory.interface.format(ethers.utils.FormatTypes.json);
//     const parsedAbi = JSON.parse(abi);

//     // Initialize storage for variables and functions
//     const publicVariables = [];
//     const publicFunctions = [];

//     // Identify public variables and functions
//     for (const item of parsedAbi) {
//       if (item.type === "function" && item.constant === true && item.inputs.length === 0) {
//         // Public variable
//         const value = await contractInstance[item.name]();
//         publicVariables.push({ name: item.name, value: value.toString() });
//       } else if (item.type === "function") {
//         // Public function
//         publicFunctions.push(item.name);
//       }
//     }

//     // Display public variables and their current values
//     console.log("Public Variables:");
//     for (const variable of publicVariables) {
//       console.log(`${variable.name}: ${variable.value}`);
//     }

//     // Display public functions
//     console.log("\nPublic Functions:");
//     for (const func of publicFunctions) {
//       console.log(func);
//     }
//   });
