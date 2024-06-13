const { ethers } = require("ethers");

async function main() {
  // Connect to the Ethereum network (using Hardhat network as example)
  const provider = new ethers.providers.JsonRpcProvider("http://127.0.0.1:8545");

  // Define the sha256 precompiled contract address
  const sha256Address = "0x0000000000000000000000000000000000000002";

  // Sample data to hash
  const data = ethers.utils.toUtf8Bytes("Hello, Ethereum!");

  // Prepare the transaction
  const tx = {
    to: sha256Address,
    data: data
  };

  // Call the precompiled contract
  try {
    const result = await provider.call(tx);
    console.log("sha256 result:", ethers.utils.hexlify(result));
  } catch (error) {
    console.error("Error calling sha256:", error);
  }
}

main().catch(console.error);
