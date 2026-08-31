import type { GameState, Score, Tablet, Row, GameActions, LeaderBoardItem } from "./models";
import { get } from "svelte/store";
import {
  playerScore,
  playerBest,
  getRanked2048,
  get2048,
  playerSigner,
  playerBalance,
  getToolkit,
  getPlayerName,
  getWalletAddress,
  set2048,
  busy,
  leaderBoard,
  waitForOperation,
  getStorage,
  sendOperation,
  gameStorageFromReceipt,
  originatedContractFromReceipt,
  retryAsync,
} from "./smart_contract";
import { logError, isBalanceTooLowError } from "./error"


export type RankedStorage = {
  games: Record<string, string>;              // player -> game
  players: Record<string, string>;              // game   -> player
  owners: Record<string, string>;              // player -> owner
  names: Record<string, string>;              // owner  -> name
  scores: Record<string, Score>;               // owner  -> score
  leader_board: LeaderBoardItem[];              // reversed
};

export const readRankedData = async () => {
  try {
    const signer = get(playerSigner);
    const rankedStorage: RankedStorage = await getStorage(getRanked2048());
    console.log("Ranked storage", rankedStorage);
    const currentLeaderBoard = rankedStorage.leader_board.map(elem => ({
      ...elem,
      name: rankedStorage.names[elem.owner] ?? "anonymous",
      elapsed_time: -1 * elem.elapsed_time
    }));
    console.log("Leaderboard:", currentLeaderBoard);
    leaderBoard.set(currentLeaderBoard.reverse());

    if (!signer) return;

    const player = await signer.publicKeyHash();
    const maybeAddress = rankedStorage.games[player];
    if (maybeAddress) set2048(maybeAddress);
    const owner = rankedStorage.owners[player];
    const bestPair = rankedStorage.scores[owner];
    const best = bestPair ? { max_tile: bestPair.max_tile, elapsed_time: -1 * bestPair.elapsed_time } : null;
    playerBest.set(best);
  } catch (e) {
    logError(e, "readRankedData()");
    throw e;
  }
};

export type GameStorage = {
  grid: number[][];
  start_time: string;
  startDate: Date | null;
  creator: string;
  player: string;
  score: Score;
};

const tabletOfGameStorage = (gameStorage: GameStorage): Tablet => {
  const [max_tile, elapsed_time] = [gameStorage.score.max_tile, -1 * gameStorage.score.elapsed_time];
  const tablet = gameStorage.grid.map((rowGrid, top) =>
    rowGrid.map((value, left) => ({
      value,
      position: { top, left }
    }))
  );

  playerScore.set({ max_tile, elapsed_time });
  return tablet;
};

export const readGameData = async (): Promise<Tablet> => {
  try {
    const address2048 = get2048();
    if (!address2048) throw new Error("A game should have been created before trying to read it.");

    const gameStorage: GameStorage = await getStorage(address2048);
    return tabletOfGameStorage(gameStorage);
  } catch (e) {
    logError(e, "readGameData()");
    throw e;
  }
};

// The board resulting from a preconfirmed operation, taken from the new
// storage carried by its receipt: reading the head block context instead
// would show the state of the previous block (one move behind).
const tabletOfReceipt = (receipt: any, address2048: string): Tablet | null => {
  if (!receipt) return null;
  const gameStorage = gameStorageFromReceipt(receipt, address2048);
  return gameStorage ? tabletOfGameStorage(gameStorage as GameStorage) : null;
};

const genRow = (dimension: number, y: number): Row =>
  Array.from({ length: dimension }, (_, x) => ({
    value: 0,
    merged: false,
    new: false,
    swipe: false,
    position: { top: y, left: x },
    prevPosition: { top: y, left: x },
  }));

const genTablet = (dimension: number): Tablet =>
  Array.from({ length: dimension }, (_, y) => genRow(dimension, y));

// A position is playable while there is an empty cell or two equal adjacent
// tiles. The contract has no explicit game-over state: a move on a full grid
// fails when it tries to spawn the new tile, so the loss must be detected
// client-side from the board.
const hasMoves = (tablet: Tablet): boolean => {
  const n = tablet.length;
  for (let y = 0; y < n; y++)
    for (let x = 0; x < n; x++) {
      const v = tablet[y][x].value;
      if (v === 0) return true;
      if (x + 1 < n && tablet[y][x + 1].value === v) return true;
      if (y + 1 < n && tablet[y + 1][x].value === v) return true;
    }
  return false;
};

const nextState = (state: GameState, newTablet: Tablet): GameState => ({
  ...state,
  finished: !hasMoves(newTablet),
  tablet: newTablet,
});

// The contract accepts a move that does not change the grid as a silent
// no-op ([], st): the operation is included and pays fees for nothing. The
// shift is deterministic, so compute it client-side (same greedy pairwise
// merge as the contract's _move_left) and skip sending such moves entirely.
const shiftLine = (line: number[]): number[] => {
  const nonZero = line.filter((v) => v !== 0);
  const merged: number[] = [];
  for (let i = 0; i < nonZero.length; i++) {
    if (i + 1 < nonZero.length && nonZero[i] === nonZero[i + 1]) {
      merged.push(nonZero[i] * 2);
      i++;
    } else merged.push(nonZero[i]);
  }
  while (merged.length < line.length) merged.push(0);
  return merged;
};

const shiftGrid = (grid: number[][], dir: Direction): number[][] => {
  const reverse = (l: number[]) => [...l].reverse();
  const transpose = (g: number[][]) =>
    g[0].map((_, x) => g.map((row) => row[x]));
  switch (dir) {
    case "left":
      return grid.map(shiftLine);
    case "right":
      return grid.map((r) => reverse(shiftLine(reverse(r))));
    case "up":
      return transpose(transpose(grid).map(shiftLine));
    case "down":
      return transpose(
        transpose(grid).map((r) => reverse(shiftLine(reverse(r))))
      );
  }
};

const moveChangesGrid = (tablet: Tablet, dir: Direction): boolean => {
  const grid = tablet.map((row) => row.map((cell) => Number(cell.value)));
  return JSON.stringify(shiftGrid(grid, dir)) !== JSON.stringify(grid);
};

type Direction = "up" | "down" | "left" | "right";

const move = async (dir: Direction): Promise<Tablet> => {
  busy.set(true);
  const Tezos = getToolkit();
  const signer = get(playerSigner);
  if (!signer) {
    const err = new Error("Connect and insert coin before moving.");
    logError(err, "move()");
    busy.set(false);
    throw err;
  }

  const address2048 = get2048();
  if (!address2048) {
    const err = new Error("A game should have been created before trying to read it.");
    logError(err, "move()");
    busy.set(false);
    throw err;
  }

  try {
    Tezos.setProvider({ signer });
    const contract2048 = await Tezos.contract.at(address2048).catch(e => {
      logError(e, "move() Tezos.contract.at");
      throw e;
    });
    const move = (contract2048.methodsObject as any)[dir]();
    const receipt = await sendOperation(move, `move().send(${dir})`);

    const pkh = await signer.publicKeyHash();
    await Promise.all([
      Tezos.tz.getBalance(pkh)
        .then((bal) => playerBalance.set(bal))
        .catch((e) => { logError(e, "move() balance refresh"); }),
      readRankedData().catch((e) => { logError(e, "move() readRankedData"); }),
    ]);

    const tablet =
      tabletOfReceipt(receipt, address2048) ?? (await readGameData());
    return tablet;
  } catch (e) {
    if (isBalanceTooLowError(e)) {
      logError("insufficient funds for moving, insert extra coins!", `move(${dir})`);
    } else {
      logError(e, `move(${dir})`);
    }
    throw e;
  } finally {
    busy.set(false);
  }
};

export const genNewGame = async (dimension: number): Promise<GameState> => {
  busy.set(true);
  const Tezos = getToolkit();
  const walletAddress = getWalletAddress();

  if (!walletAddress) {
    const err = new Error("Connect wallet before starting a new game.");
    logError(err, "genNewGame()");
    busy.set(false);
    throw err;
  }


  const signer = get(playerSigner);
  if (!signer) {
    const err = new Error("Insert a coin before starting a new game.");
    logError(err, "genNewGame()");
    busy.set(false);
    throw err;
  }

  try {
    Tezos.setProvider({ signer });

    if (!get2048()) {
      const contractRanked2048 = await Tezos.contract.at(getRanked2048()).catch(e => {
        logError(e, "genNewGame() contract.at(ranked2048)");
        throw e;
      });
      const callCreate = await contractRanked2048.methodsObject
        .create({ 0: walletAddress, 1: getPlayerName() });
      const createReceipt = await sendOperation(callCreate, "genNewGame()");
      // The game contract address is in the receipt (internal origination);
      // the head block context only knows it once the block is published.
      const originated = createReceipt
        ? originatedContractFromReceipt(createReceipt)
        : null;
      if (originated) set2048(originated);
      await readRankedData().catch(e => logError(e, "genNewGame() readRankedData after create"));
    }

    const address2048 = get2048();
    if (!address2048) {
      const err = new Error("Failed to find game contract address");
      logError(err, "genNewGame()");
      throw err;
    }

    // Retried: a freshly originated contract is only preconfirmed, the head
    // block context serves it once the block is published.
    const contract2048 = await retryAsync(() =>
      Tezos.contract.at(address2048)
    ).catch(e => {
      logError(e, "genNewGame() contract.at(2048)");
      throw e;
    });

    const callNew = contract2048.methodsObject.new_game();
    const newGameReceipt = await sendOperation(callNew, "genNewGame() new_game.send");

    const pkh = await signer.publicKeyHash();
    await Promise.all([
      Tezos.tz.getBalance(pkh)
        .then((bal) => playerBalance.set(bal))
        .catch((e) => { logError(e, "genNewGame() balance refresh"); }),
      readRankedData().catch((e) => { logError(e, "genNewGame() readRankedData"); }),
    ]);

    const tablet =
      tabletOfReceipt(newGameReceipt, address2048) ?? (await readGameData());
    const actions: GameActions = {
      ArrowUp: async (state) =>
        moveChangesGrid(state.tablet, "up")
          ? nextState(state, await move("up"))
          : state,
      ArrowDown: async (state) =>
        moveChangesGrid(state.tablet, "down")
          ? nextState(state, await move("down"))
          : state,
      ArrowLeft: async (state) =>
        moveChangesGrid(state.tablet, "left")
          ? nextState(state, await move("left"))
          : state,
      ArrowRight: async (state) =>
        moveChangesGrid(state.tablet, "right")
          ? nextState(state, await move("right"))
          : state,
    };

    const gs = { dimension, finished: false, tablet, actions };
    return gs;
  } catch (e) {
    logError(e, "genNewGame()");
    throw e;
  } finally {
    busy.set(false);
  }
};

export const genInitialState = (dimension: number): GameState => {
  const tablet = genTablet(dimension);

  const actions: GameActions = {
    ArrowUp: async (state) => nextState(state, tablet),
    ArrowDown: async (state) => nextState(state, tablet),
    ArrowLeft: async (state) => nextState(state, tablet),
    ArrowRight: async (state) => nextState(state, tablet),
  };

  return { dimension, finished: false, tablet, actions };
};