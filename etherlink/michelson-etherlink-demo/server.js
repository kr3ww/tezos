const express = require('express');
const { exec } = require('child_process');
const util = require('util');
const execPromise = util.promisify(exec);
const bodyParser = require('body-parser');
const fs = require('fs');
const path = require('path');

const app = express();
const port = 3000;

let deployedContracts = {};

app.use(bodyParser.json());
app.use(bodyParser.urlencoded({ extended: true }));

app.use(express.static('public'));

app.get('/contracts', (req, res) => {
    fs.readdir('./contracts', (err, files) => {
        if (err) {
            return res.status(500).send('Unable to scan contracts directory');
        }
        res.json(files);
    });
});

app.get('/contracts/:name', (req, res) => {
    const filePath = path.join(__dirname, 'contracts', req.params.name);
    fs.readFile(filePath, 'utf8', (err, data) => {
        if (err) {
            return res.status(500).send('Unable to read contract file');
        }
        res.send(data);
    });
});

app.post('/deploy_solidity', async (req, res) => {
    try {
        const { source, contractName, args, deployName } = req.body;

        let cmd;
        if (args) {
            cmd = `npx hardhat deploy-solidity --source ${source} --name ${contractName} --args '[${args}]' --network michelsonEtherlink`;
        } else {
            cmd = `npx hardhat deploy-solidity --source ${source} --name ${contractName} --network michelsonEtherlink`;
        }

        const { stdout, stderr } = await execPromise(cmd);

        if (stderr) {
            console.error(`Error deploying solidity contract: ${stderr}`);
            res.status(500).send(`Solidity deploy error: ${stderr}`);
            return;
        }

        const address = stdout.split('Solidity contract deployed to:')[1].trim();

        deployedContracts[deployName] = { source, address, contractName, storage: 0 };
        res.json({ address });
    } catch (error) {
        res.status(500).send(`Solidity deploy error: ${error.message}`);
    }
});

app.post('/deploy_michelson', async (req, res) => {
    try {
        const { source, initialStorage, deployName } = req.body;
        const contractName = source.split('.')[0];

        const { stdout, stderr } = await execPromise(`npx hardhat deploy-michelson --source contracts/${source} --storage ${initialStorage} --network michelsonEtherlink`);

        if (stderr) {
            console.error(`Error deploying michelson contract: ${stderr}`);
            res.status(500).send(`Michelson deploy error: ${stderr}`);
            return;
        }

        const address = stdout.split('Michelson contract deployed to:')[1].trim();

        deployedContracts[deployName] = { source, address, contractName, storage: initialStorage };
        res.json({ address });
    } catch (error) {
        res.status(500).send(`Michelson deploy error: ${error.message}`);
    }
});

app.post('/execute_solidity', async (req, res) => {
    const { deployName, method, args } = req.body;
    const contract = deployedContracts[deployName];

    if (!contract) {
        return res.status(404).send(`Contract with deployName ${deployName} not found`);
    }

    const { source, address, contractName, _storage } = contract;

    try {
        let cmd;
        if (args) {
            cmd = `npx hardhat call-solidity --address ${address} --source ${source} --name ${contractName} --method ${method} --args '[${args}]' --network michelsonEtherlink`;
        } else {
            cmd = `npx hardhat call-solidity --address ${address} --source ${source} --name ${contractName} --method ${method} --network michelsonEtherlink`;
        }

        const { stdout, stderr } = await execPromise(cmd);

        if (stderr) {
            console.error(`Error executing solidity contract: ${stderr}`);
            res.status(500).send(`Solidity execute error: ${stderr}`);
            return;
        }

        res.json({ address, source, result: stdout });
    } catch (error) {
        res.status(500).send(`Execute error: ${error.message}`);
    }
});

app.post('/execute_michelson', async (req, res) => {
    const { deployName, parameter } = req.body;
    const contract = deployedContracts[deployName];

    if (!contract) {
        return res.status(404).send(`Contract with deployName ${deployName} not found`);
    }

    const { source, address, _contractName, _previousStorage } = contract;

    try {
        const { stdout: executeStdout, stderr: executeStderr } = await execPromise(`npx hardhat call-michelson --address ${address} --parameter ${parameter} --network michelsonEtherlink`);

        if (executeStderr) {
            console.error(`Error executing michelson contract: ${executeStderr}`);
            res.status(500).send(`Michelson execute error: ${executeStderr}`);
            return;
        }

        const { stdout: fetchStdout, stderr: fetchStderr } = await execPromise(`npx hardhat get-michelson-storage --address ${address} --network michelsonEtherlink`);

        if (fetchStderr) {
            console.error(`Error fetching michelson storage: ${fetchStderr}`);
            res.status(500).send(`Michelson fetch storage error: ${fetchStderr}`);
            return;
        }

        const newStorage = fetchStdout.split('Storage:')[1].trim();
        deployedContracts[deployName].storage = newStorage;
        res.json({ address, source, newStorage });
    } catch (error) {
        res.status(500).send(`Execute error: ${error.message}`);
    }
});

app.get('/deployed/:deployName', (req, res) => {
    const contractDetails = deployedContracts[req.params.deployName];
    if (!contractDetails) {
        return res.status(404).send('Instance not found');
    }
    res.json(contractDetails);
});

const server = app.listen(port, () => {
    console.log(`Server is running on http://localhost:${port}`);
});