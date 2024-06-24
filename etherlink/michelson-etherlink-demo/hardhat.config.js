require("@nomiclabs/hardhat-ethers");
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

task("deploy-michelson", "Calls the deployer precompiled contract")
  .addParam("file", "The path to the file containing the contract to be deployed source code")
  .addParam("storage", "The initial storage of the deployed contract")
  .setAction(async (taskArgs, hre) => {
    const { file, storage } = taskArgs;

  // Read the file contents
  const code = fs.readFileSync(path.resolve(file), "utf8");

  const code_bytes = hre.ethers.utils.toUtf8Bytes(code);
  const storage_bytes = hre.ethers.utils.toUtf8Bytes(storage);

  const code_length = hre.ethers.utils.zeroPad(hre.ethers.utils.arrayify(code_bytes.length), 4);
  const storage_length = hre.ethers.utils.zeroPad(hre.ethers.utils.arrayify(storage_bytes.length), 4);

  const data = hre.ethers.utils.concat([code_length, code_bytes, storage_length, storage_bytes]);

  const deployerAddress = "0xff00000000000000000000000000000000000002";

  // Get signer
  const signers = await hre.ethers.getSigners();
  const signer = signers[0];

  // Prepare the transaction
  const tx = {
    to: deployerAddress,
    data: data,
    gasLimit: 1000000 // Adjust gas limit as needed
  };

  // Send the transaction
  try {
    const txResponse = await signer.sendTransaction(tx);
    const txReceipt = await txResponse.wait();
    console.log("Transaction receipt:", txReceipt);
  } catch (error) {
    console.error("Error sending transaction to deployer:", error);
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

task("call-michelson", "Calls a michelson contract")
  .addParam("address", "The contract address")
  .addParam("parameter", "The parameters to pass to the entrypoint")
  .setAction(async (taskArgs, hre) => {
    const { address, parameter } = taskArgs;

    const tx = {
      to: address,
      data: hre.ethers.utils.toUtf8Bytes(parameter)
    };

    // Get signer
    const signers = await hre.ethers.getSigners();
    const signer = signers[0];

    // Send the transaction
    try {
      const txResponse = await signer.sendTransaction(tx);
      const txReceipt = await txResponse.wait();
      console.log("Transaction receipt:", txReceipt);
    } catch (error) {
      console.error("Error sending transaction to deployer:", error);
    }
});

task("deploy-solidity", "Deploys a smart contract")
  .addParam("source", "The name of the file inside the contracts directory containing the contract")
  .addParam("name", "The name of the contract")
  .addOptionalParam("args", "The arguments to pass to the contract constructor", "[]", types.json)
  .setAction(async (taskArgs, hre) => {
    const { source, name, args } = taskArgs;

    await hre.run("compile");

    const artifacts = await hre.artifacts.readArtifact("contracts/" + source + ":" + name);
    const signers = await hre.ethers.getSigners();
    const signer = signers[0];

    const factory = await hre.ethers.getContractFactory(artifacts.abi, artifacts.bytecode, signer);

    // Parse args to ensure it's an array
    const constructorArgs = JSON.parse(args);

    const contract = await factory.deploy(...constructorArgs);

    let receipt = await contract.deployTransaction.wait();

    console.log(`Contract deployed to: ${contract.address}`);
    console.log("Transaction receipt:", receipt);
  });
  
task("call-solidity", "Gets the values of a solidity contract")
  .addParam("address", "The contract address")
  .addParam("source", "The name of the file inside the contracts directory containing the contract")
  .addParam("name", "The name of the contract")
  .addParam("method", "The name of the function to call")
  .addOptionalParam("args", "The arguments to pass to the function")
  .setAction(async (taskArgs, hre) => {
    const { address, source, name, method, args } = taskArgs;

    const artifacts = await hre.artifacts.readArtifact("contracts/" + source + ":" + name);
    const signers = await hre.ethers.getSigners();
    const signer = signers[0];

    const contract = new hre.ethers.Contract(address, artifacts.abi, signer);

    console.log("contract:", contract);

    const functionArgs = args ? JSON.parse(args) : [];

    const result = await contract[method](...functionArgs);

    console.log("Result:", result);
  });