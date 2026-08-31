<script lang="ts">
  export let dimension: number;
  export let title: string;

  import Tablet from "./components/Tablet.svelte";
  import Header from "./components/Header.svelte";
  import Leaderboard from "./components/LeaderBoard.svelte";
  import ErrorLog from "./components/ErrorLog.svelte";

  import { onMount, onDestroy } from "svelte";
  import type { GameState, GameKeys } from "./models";
  import { genInitialState, genNewGame, readRankedData } from "./game";
  import { busy, setNetwork } from "./smart_contract";
  import { errors } from "./error";

  let gameState: GameState;
  let showLeaderboard = false;
  let showErrors = false;

  // watch error store so we auto-pop the error modal when something breaks
  const unsubErrors = errors.subscribe((list) => {
    if (list.length > 0) {
      showErrors = true;
    }
  });

  onDestroy(() => {
    unsubErrors();
  });

  const newGame = async () => {
    busy.set(true);
    try {
      gameState = await genNewGame(dimension);
    } finally {
      busy.set(false);
    }
  };

  onMount(() => {
    gameState = genInitialState(dimension);
    setNetwork("Tezlink");
  });

  const isGameKey = (k: string): k is GameKeys =>
    k === "ArrowUp" ||
    k === "ArrowDown" ||
    k === "ArrowLeft" ||
    k === "ArrowRight";

  const handleKeydown = async (event: KeyboardEvent) => {
    // If leaderboard or error modal is open, swallow movement keys
    if (showLeaderboard || showErrors) {
      if (event.key === "Escape") {
        event.preventDefault();
        showLeaderboard = false;
        showErrors = false;
      }
      return;
    }

    if ($busy) return; // don't allow moves while busy
    if (gameState?.finished) return; // game over: start a new game to play on

    if (isGameKey(event.key) && gameState?.actions[event.key]) {
      event.preventDefault();
      busy.set(true);
      try {
        gameState = await gameState.actions[event.key](gameState);
      } catch (err) {
        console.error("Move error:", err);
        // move() already logs to ErrorLog store
      } finally {
        busy.set(false);
      }
    }
  };
</script>

<svelte:window on:keydown={handleKeydown} />

<main class="shell">
  <h1 class="game-title">{title}</h1>

  {#if gameState}
    <!-- Top controls / wallet / scores -->
    <section class="topbar">
      <Header
        on:click={newGame}
        on:showLeaderboard={async () => {
          await readRankedData();
          showLeaderboard = true;
        }}
      />
    </section>

    <!-- Game board centered below -->
    <section class="board-wrap">
      {#if gameState.finished}
        <div class="game-over">Game over — press New Game to play again</div>
      {/if}
      <Tablet tablet={gameState.tablet} />
    </section>
  {/if}

  <Leaderboard
    open={showLeaderboard}
    on:close={() => (showLeaderboard = false)}
  />
  <ErrorLog open={showErrors} on:close={() => (showErrors = false)} />
</main>

<style>
  .game-over {
    text-align: center;
    font-weight: 700;
    font-size: 22px;
    color: var(--text);
    margin-bottom: 10px;
  }

  :global(:root) {
    --bg: #faf8ef;
    --text: #776e65;
    --accent: #8f7a66;
    --board: #bbada0;
    --cell: #cdc1b4;
    --gap: 15px;
    --pad: 15px;
    --font: "Clear Sans", "Helvetica Neue", Arial, sans-serif;
  }

  :global(body) {
    background: var(--bg);
  }

  .shell {
    min-height: 100%;
    display: grid;
    grid-auto-rows: min-content;
    align-content: start;
    justify-content: center;
    padding: 24px 16px 48px;
    color: var(--text);
    font-family: var(--font);
  }

  .game-title {
    font-size: 80px;
    font-weight: 700;
    margin: 0 0 12px 0;
    line-height: 1;
    letter-spacing: 1px;
    text-align: center;
  }

  .topbar {
    width: 100%;
    max-width: 520px;
    margin: 0 auto 24px;
    display: grid;
  }

  .board-wrap {
    display: grid;
    place-items: center;
  }

  @media (max-width: 520px) {
    .game-title {
      font-size: 56px;
    }
    .topbar {
      max-width: 100%;
    }
  }
</style>
