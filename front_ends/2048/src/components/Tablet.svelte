<script lang="ts">
  import type { Tablet as TabletType } from "../models";
  import { busy } from "../smart_contract";
  import Tile from "./Tile.svelte";

  export let tablet: TabletType;

  const GAP = 15;
  const PAD = 15;

  // number of rows/cols (usually 4)
  $: dim = Math.max(1, tablet?.length ?? 4);

  // aim for ~500px total board outer size
  const TARGET = 500;
  $: tilePx = Math.floor((TARGET - 2 * PAD - (dim - 1) * GAP) / dim);
  $: boardPx = 2 * PAD + dim * tilePx + (dim - 1) * GAP;

  let showOverlay = false;
  let timer: ReturnType<typeof setTimeout> | null = null;

  $: {
    if ($busy) {
      if (!showOverlay && timer === null) {
        timer = setTimeout(() => {
          showOverlay = true;
          timer = null;
        }, 1500);
      }
    } else {
      showOverlay = false;
      if (timer !== null) {
        clearTimeout(timer);
        timer = null;
      }
    }
  }
</script>

<div
  class="wrapper"
  aria-busy={$busy}
  style="width:{boardPx}px; height:{boardPx}px; padding:{PAD}px;"
>
  <div
    class="grid"
    style="
      grid-template-columns: repeat({dim}, {tilePx}px);
      grid-template-rows: repeat({dim}, {tilePx}px);
      gap:{GAP}px;
    "
  >
    {#each [...Array(dim * dim).keys()] as box}
      <div class="box box-{box}"></div>
    {/each}
  </div>

  <div class="tiles">
    {#each tablet.flatMap((row) => row) as tile}
      {#if tile.position && tile.value !== 0}
        <Tile {tile} tileSize={tilePx} gap={GAP} pad={PAD} />
      {/if}
    {/each}
  </div>

  {#if showOverlay}
    <div class="busy-overlay" role="status" aria-live="polite">
      <div class="spinner" />
      <div class="busy-text">Working…</div>
    </div>
  {/if}
</div>

<style>
  .wrapper {
    position: relative;
    box-sizing: border-box; /* ✅ width/height now include padding */
    background-color: var(--board);
    border-radius: 6px;
    /* removed the inset shadow that caused the “two colours” band */
    /* box-shadow: 0 8px 0 rgba(0, 0, 0, 0.06) inset; */
  }

  .grid {
    display: grid;
  }

  .box {
    background-color: var(--cell);
    border-radius: 3px;
  }

  .tiles {
    position: absolute;
    inset: 0;
    pointer-events: none;
  }

  .busy-overlay {
    position: absolute;
    inset: 0;
    background: rgba(250, 248, 239, 0.55);
    display: grid;
    place-items: center;
    z-index: 5;
    border-radius: 6px;
  }
  .spinner {
    width: 48px;
    height: 48px;
    border: 6px solid var(--board);
    border-top-color: var(--accent);
    border-radius: 50%;
    animation: spin 0.9s linear infinite;
    margin-bottom: 8px;
  }
  .busy-text {
    font-weight: 700;
    color: var(--accent);
  }
  @keyframes spin {
    to {
      transform: rotate(360deg);
    }
  }
</style>
