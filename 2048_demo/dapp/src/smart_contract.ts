import { TezosToolkit } from "@taquito/taquito";
import { InMemorySigner } from "@taquito/signer";
import { writable } from "svelte/store";
import type { NamedLeaderBoardItem, Score } from "./models";
import BigNumber from "bignumber.js";
import * as api from "@tzkt/sdk-api";
import { logError } from "./error";

export type NetworkChoice = "Tezlink" | "Ghostnet";

const RPC_BY_NETWORK: Record<NetworkChoice, string> = {
    Ghostnet: "https://rpc.ghostnet.teztnets.com",
    Tezlink: "http://127.0.0.1:30047/tezlink",
};

const API_BY_NETWORK: Record<NetworkChoice, string> = {
    Ghostnet: "https://api.ghostnet.tzkt.io",
    Tezlink: "http://127.0.0.1:30048/",
};

const RANKED_2048_BY_NETWORK: Record<NetworkChoice, string> = {
    Ghostnet: "KT1Tki3iQxgG7Hm7uMwxvVfUikzzLfftc6Wz",
    Tezlink: "KT1TEuwutnvXFGzjbPFZmZZGF4uciLBwBPtc",
};

export const playerSigner = writable<InMemorySigner | null>(null);
export const playerBalance = writable<BigNumber | null>(null);
export const playerBest = writable<Score | null>(null);
export const playerScore = writable<Score | null>(null);
export const leaderBoard = writable<Array<NamedLeaderBoardItem>>([]);
export const selectedNetwork = writable<NetworkChoice>("Tezlink");
export const busy = writable<boolean>(false);

// We'll mirror the selectedNetwork store into this local var so we can
// use it in normal TS functions without `$store` syntax.
let currentNetwork: NetworkChoice = "Tezlink";
selectedNetwork.subscribe((value) => {
    currentNetwork = value;
});

export const rpcUrl = (): string => RPC_BY_NETWORK[currentNetwork];
export const apiUrl = (): string => API_BY_NETWORK[currentNetwork];
export const getRanked2048 = (): string =>
    RANKED_2048_BY_NETWORK[currentNetwork];

let Tezos = new TezosToolkit(rpcUrl());
export const getToolkit = () => Tezos;

export const setNetwork = (n: NetworkChoice) => {
    selectedNetwork.set(n);
    Tezos = new TezosToolkit(rpcUrl());
    api.defaults.baseUrl = apiUrl();
};

let contract2048: string | undefined;
export const get2048 = () => contract2048;
export const set2048 = (address: string | undefined) => {
    contract2048 = address;
};

const MAXIMUM_GAS_LIMIT = 10000

// PoC (L2-1986): instant confirmations. Inject the operation through the
// synchronous injection RPC of the Michelson runtime and get its
// preconfirmed receipt back, without waiting for a block or the indexer.
// This is the `confirmation(0)` experience: the receipt is backed by the
// sequencer's commitment to include the operation in the announced level,
// before that block is published.
export type PreconfirmedReceipt = {
    hash: string;
    level: number;
    operation: any;
};

export const sendOperationSync = async (
    contract: any,
    err_msg: string
): Promise<PreconfirmedReceipt> => {
    const startTime = performance.now();
    const params = contract.toTransferParams({
        gasLimit: MAXIMUM_GAS_LIMIT,
        fee: 47,
    });
    const prepared = await Tezos.prepare.transaction(params);
    const forgeParams = await Tezos.prepare.toForge(prepared);
    const forgedBytes = await Tezos.rpc.forgeOperations(forgeParams);
    // 0x03 is the watermark of generic operations.
    const signed = await Tezos.signer.sign(forgedBytes, new Uint8Array([3]));
    const response = await fetch(`${rpcUrl()}/injection/operation_sync`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(signed.sbytes),
    });
    if (!response.ok) {
        const body = await response.text();
        throw new Error(
            `sync injection failed (${response.status} ${err_msg}): ${body}`
        );
    }
    const receipt = (await response.json()) as PreconfirmedReceipt;
    console.log(
        `Preconfirmed ${receipt.hash} at level ${receipt.level} in ${(
            performance.now() - startTime
        ).toFixed(0)}ms`
    );
    return receipt;
};

export const sendOperation = async (contract: any, err_msg: string) => {
    switch (currentNetwork) {
        case "Tezlink": {
            try {
                // Instant confirmation path: the preconfirmed receipt is the
                // confirmation, no indexer polling needed.
                await sendOperationSync(contract, err_msg);
                break;
            } catch (e) {
                logError(
                    e,
                    `sendOperationSync() ${err_msg} — falling back to block confirmation`
                );
            }
            const op = await contract.send({ gasLimit: MAXIMUM_GAS_LIMIT, fee: 47 }).catch((e: unknown) => {
                logError(e, err_msg);
                throw e;
            });
            await waitForOperation(op.hash).catch(e => {
                logError(e, `waitForOperation() ${err_msg} `);
                throw e;
            });
            break;
        }
        case "Ghostnet": {
            const op = await contract.send().catch((e: unknown) => {
                logError(e, err_msg);
                throw e;
            });
            await waitForOperation(op.hash).catch(e => {
                logError(e, `waitForOperation() ${err_msg} `);
                throw e;
            });
            break;
        }
    }
};

export const waitForOperation = async (hash: string) => {
    console.log("Hash:", hash);
    let op: any[] = [];
    let tries = 0;
    if (currentNetwork === "Tezlink") {
        while (op.length === 0 && tries < 200) {
            try {
                op = await api.operationsGetByHash(hash);
            } catch (e) {
                logError(e, "waitForOperation");
            }
            tries++;
            await new Promise((r) => setTimeout(r, 100));
        }
    } else {
        while (op.length === 0 && tries < 20) {
            try {
                op = await api.operationsGetByHash(hash);
            } catch (e) {
                logError(e, "waitForOperation");
            }
            tries++;
            await new Promise((r) => setTimeout(r, 1000));
        }
    }
    if (op.length === 0) {
        logError(
            `Operation ${hash} not found after ${tries} attempts`,
            "waitForOperation"
        );
    }
    return op;
};

export const getStorage = async (addr: string) => {
    try {
        const rawStorage = await api.contractsGetStorage(addr);
        const serializedStorage = await rawStorage.text();
        return JSON.parse(serializedStorage);
    } catch (e) {
        logError(e, `getStorage(${addr})`);
        throw e;
    }
};

let playerName = "";
export const getPlayerName = () => playerName;
export const setPlayerName = (name: string) => {
    playerName = name?.trim() || "anonymous";
};

let walletAddress: string | undefined;
export const getWalletAddress = () => walletAddress;
export const setWalletAddress = (addr: string | undefined) => {
    walletAddress = addr;
};
