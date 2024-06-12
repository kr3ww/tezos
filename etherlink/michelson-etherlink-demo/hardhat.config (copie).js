require("@nomicfoundation/hardhat-toolbox");

/** @type import('hardhat/config').HardhatUserConfig */
module.exports = {
  solidity: "0.8.24",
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
