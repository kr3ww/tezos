const express = require('express');
const { exec, execFile } = require('child_process');
const bodyParser = require('body-parser');
const fs = require('fs');
const path = require('path');
const kill = require('tree-kill');

const app = express();
const port = 3000;

let instanceCounter = {};
let deployedContracts = {};
let sequencerProcess, executorProcess;

function startBackgroundProcesses() {
    executorProcess = exec('./rollup-node-command.sh http://nexus.thrim.me:8732/', (error, stdout, stderr) => {
        if (error) {
            console.error(`Error starting rollup node: ${stderr}`);
            return;
        }
        console.log(`Rollup node started: ${stdout}`);
    });

    setTimeout(function(){
        sequencerProcess = exec('./sequencer-command.sh', (error, stdout, stderr) => {
            if (error) {
                console.error(`Error starting sequencer: ${stderr}`);
                return;
            }
            console.log(`Sequencer started: ${stdout}`);
        });
    }, 10000);
}

function stopBackgroundProcesses() {
    if (sequencerProcess) {
        kill(sequencerProcess.pid);
    }
    if (executorProcess) {
        kill(executorProcess.pid);
    }
}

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

app.post('/deploy', (req, res) => {
    const { contract, initialStorage, deployName } = req.body;
    execFile('./deploy.sh', [contract, initialStorage], (error, stdout, stderr) => {
        if (error) {
            return res.status(500).send(`Deploy error: ${stderr}`);
        }
        const address = stdout.trim();
        const instanceName = deployName || `${contract}-${(instanceCounter[contract] = (instanceCounter[contract] || 0) + 1)}`;
        deployedContracts[instanceName] = { contract, address, storage: initialStorage };
        res.json({ instanceName, address });
    });
});

app.post('/execute', (req, res) => {
    const { instanceName, parameter } = req.body;
    const { address } = deployedContracts[instanceName];
    execFile('./execute.sh', [address, parameter], (error, stdout, stderr) => {
        if (error) {
            return res.status(500).send(`Execute error: ${stderr}`);
        }
        const newStorage = stdout.trim();
        deployedContracts[instanceName].storage = newStorage;
        res.json({ newStorage });
    });
});

app.get('/deployed/:instanceName', (req, res) => {
    const contractDetails = deployedContracts[req.params.instanceName];
    if (!contractDetails) {
        return res.status(404).send('Instance not found');
    }
    res.json(contractDetails);
});

app.post('/shutdown', (req, res) => {
    stopBackgroundProcesses();
    instanceCounter = {};
    deployedContracts = {};
    startBackgroundProcesses();
    res.send('Server has been restarted and all contracts have been cleared.');
});

const server = app.listen(port, () => {
    console.log(`Server is running on http://localhost:${port}`);
    startBackgroundProcesses();
});
