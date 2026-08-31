import { TezosToolkit, OpKind } from "@taquito/taquito";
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

// PoC (L2-1986): allow overriding the endpoints and the ranked contract from
// the URL, so a locally launched sandbox can be used without rebuilding:
//   http://localhost:5173/?rpc=<node>/tezlink&api=none&kt1=<KT1...>
// `api=none` disables TzKT: storage is then read from the node RPC directly.
const urlParams =
    typeof window !== "undefined"
        ? new URLSearchParams(window.location.search)
        : new URLSearchParams();
const paramOverride = (key: string): string | null => urlParams.get(key);

export const rpcUrl = (): string =>
    paramOverride("rpc") ?? RPC_BY_NETWORK[currentNetwork];
export const apiUrl = (): string =>
    paramOverride("api") ?? API_BY_NETWORK[currentNetwork];
export const getRanked2048 = (): string =>
    paramOverride("kt1") ?? RANKED_2048_BY_NETWORK[currentNetwork];
const tzktDisabled = (): boolean => apiUrl() === "none";

let Tezos = new TezosToolkit(rpcUrl());
export const getToolkit = () => Tezos;
if (!tzktDisabled()) {
    api.defaults.baseUrl = apiUrl();
}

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

// Estimate the operation together with the reveal that gets prepended for a
// fresh key. Single-operation estimation (estimate.transfer) ignores the
// reveal entirely, and the reveal auto-prepended at preparation time carries
// hardcoded L1-tuned fee/gas defaults that underpay the per-byte component of
// the Michelson-runtime minimal fee. Batch estimation returns a leading
// reveal estimate computed from the live fee parameters.
const estimateWithReveal = async (transferParams: any) => {
    const estimates = await Tezos.estimate.batch([
        { kind: OpKind.TRANSACTION, ...transferParams },
    ]);
    const tx = estimates[estimates.length - 1];
    const reveal = estimates.length > 1 ? estimates[0] : null;
    return { reveal, tx };
};

export const sendOperationSync = async (
    contract: any,
    err_msg: string
): Promise<PreconfirmedReceipt> => {
    const startTime = performance.now();
    // Estimate explicitly and prepare with the estimated values: [prepare]
    // alone does not estimate (fee 0, hard gas limit), and the minimal fee
    // scales with the declared gas limit, so fees and limits must be set
    // consistently.
    const { reveal, tx } = await estimateWithReveal(
        contract.toTransferParams({})
    );
    const params = contract.toTransferParams({
        fee: tx.suggestedFeeMutez,
        gasLimit: tx.gasLimit,
        storageLimit: tx.storageLimit,
    });
    const prepared = await Tezos.prepare.transaction(params);
    // Replace the placeholder values of the auto-prepended reveal with its
    // real estimate.
    if (reveal)
        for (const content of prepared.opOb.contents as any[])
            if (content.kind === "reveal") {
                content.fee = String(reveal.suggestedFeeMutez);
                content.gas_limit = String(reveal.gasLimit);
                content.storage_limit = String(reveal.storageLimit);
            }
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
            // Estimate explicitly and send with consistent values: the
            // default send() flow declares more gas than it estimated fees
            // for, which the Michelson runtime rejects as underpaying.
            const { reveal, tx } = await estimateWithReveal(
                contract.toTransferParams({})
            ).catch((e: unknown) => {
                logError(e, `estimate ${err_msg}`);
                throw e;
            });
            const op = await contract.send({
                // The Michelson runtime checks the fee sum of the whole
                // batch, so the transaction also carries the reveal's share
                // (send() gives the auto-prepended reveal a default fee that
                // underpays on its own).
                fee:
                    tx.suggestedFeeMutez +
                    (reveal ? reveal.suggestedFeeMutez : 0),
                gasLimit: tx.gasLimit,
                storageLimit: tx.storageLimit,
            }).catch((e: unknown) => {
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
    if (tzktDisabled()) {
        // No indexer: blocks are fast in the sandbox, just wait one out.
        await new Promise((r) => setTimeout(r, 1000));
        return op;
    }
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

// --- PoC (L2-1986): minimal Micheline decoding for the two demo contracts,
// used when TzKT is disabled (`api=none`). Mirrors the JSON shapes TzKT
// returns for these storages.
type Micheline = any;

const leaf = (m: Micheline): string => m?.int ?? m?.string ?? m?.bytes ?? "";

const flattenPair = (m: Micheline, n: number): Micheline[] => {
    if (n <= 1) return [m];
    if (Array.isArray(m) || m?.prim !== "Pair")
        throw new Error("Micheline pair expected");
    const head: Micheline[] = m.args.slice(0, m.args.length - 1);
    const last: Micheline = m.args[m.args.length - 1];
    return [...head, ...flattenPair(last, n - head.length)];
};

const decodeMap = <V>(
    m: Micheline,
    decodeValue: (v: Micheline) => V
): Record<string, V> =>
    Object.fromEntries(
        (m as Micheline[]).map((elt) => [
            leaf(elt.args[0]),
            decodeValue(elt.args[1]),
        ])
    );

const decodeScore = (m: Micheline) => {
    const [max_tile, elapsed_time] = flattenPair(m, 2);
    return {
        max_tile: Number(leaf(max_tile)),
        elapsed_time: Number(leaf(elapsed_time)),
    };
};

const decodeRankedStorage = (m: Micheline) => {
    const [games, players, owners, names, scores, leader_board] = flattenPair(
        m,
        6
    );
    return {
        games: decodeMap(games, leaf),
        players: decodeMap(players, leaf),
        owners: decodeMap(owners, leaf),
        names: decodeMap(names, leaf),
        scores: decodeMap(scores, decodeScore),
        leader_board: (leader_board as Micheline[]).map((item) => {
            const [max_tile, elapsed_time, owner] = flattenPair(item, 3);
            return {
                max_tile: Number(leaf(max_tile)),
                elapsed_time: Number(leaf(elapsed_time)),
                owner: leaf(owner),
            };
        }),
    };
};

const decodeGameStorage = (m: Micheline) => {
    // The trailing score pair may be comb-flattened into the parent by the
    // node's unparsing (6 leaves) or kept nested (5 fields).
    const parts = flattenPair(m, 6);
    const [grid, start_time, creator, player] = parts;
    const score =
        parts.length >= 6
            ? {
                  max_tile: Number(leaf(parts[4])),
                  elapsed_time: Number(leaf(parts[5])),
              }
            : decodeScore(parts[4]);
    return {
        grid: (grid as Micheline[]).map((row: Micheline) =>
            (row as Micheline[]).map((v: Micheline) => Number(leaf(v)))
        ),
        start_time: leaf(start_time),
        startDate: null,
        creator: leaf(creator),
        player: leaf(player),
        score,
    };
};

const getStorageFromNode = async (addr: string) => {
    // The plain storage RPC returns optimized Micheline (addresses as bytes);
    // the normalized variant supports readable unparsing.
    const response = await fetch(
        `${rpcUrl()}/chains/main/blocks/head/context/contracts/${addr}/storage/normalized`,
        {
            method: "POST",
            headers: { "Content-Type": "application/json" },
            body: JSON.stringify({ unparsing_mode: "Readable" }),
        }
    );
    if (!response.ok)
        throw new Error(`storage RPC failed (${response.status}) for ${addr}`);
    const micheline = await response.json();
    return addr === getRanked2048()
        ? decodeRankedStorage(micheline)
        : decodeGameStorage(micheline);
};

export const getStorage = async (addr: string) => {
    if (tzktDisabled()) {
        try {
            return await getStorageFromNode(addr);
        } catch (e) {
            logError(e, `getStorageFromNode(${addr})`);
            throw e;
        }
    }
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
