<script lang="ts">
  import type { TileContent } from "../models";
  import { tweened } from "svelte/motion";
  import { cubicOut } from "svelte/easing";

  // tile info from game state
  export let tile: TileContent;

  // layout numbers from parent
  export let tileSize: number;
  export let gap: number;
  export let pad: number;

  // how far apart cells are
  const step = () => tileSize + gap;

  // animated positions include board padding
  const topTween = tweened(tile.position.top * step() + pad, {
    duration: 200,
    easing: cubicOut,
  });
  const leftTween = tweened(tile.position.left * step() + pad, {
    duration: 200,
    easing: cubicOut,
  });

  $: topTween.set(tile.position.top * step() + pad);
  $: leftTween.set(tile.position.left * step() + pad);

  $: top = $topTween;
  $: left = $leftTween;
</script>

{#if tile.value > 0}
  <div
    class="tile tile-{tile.value}"
    style="top:{top}px; left:{left}px; width:{tileSize}px; height:{tileSize}px; line-height:{tileSize}px;"
  >
    {tile.value}
  </div>
{/if}

<style>
  .tile {
    position: absolute;
    text-align: center;
    font-family: var(--font);
    font-weight: 700;
    border-radius: 3px;
    will-change: transform, top, left;
    transition: transform 120ms cubic-bezier(0.2, 0.8, 0.2, 1);
    box-shadow: 0 0 0 1px rgba(255, 255, 255, 0.35) inset;
    user-select: none;
  }

  .tile-2 {
    background: #eee4da;
    color: #776e65;
    font-size: calc(min(55px, 0.52 * var(--tile-fallback, 106px)));
  }
  .tile-4 {
    background: #ede0c8;
    color: #776e65;
    font-size: calc(min(55px, 0.52 * var(--tile-fallback, 106px)));
  }
  .tile-8 {
    background: #f2b179;
    color: #f9f6f2;
    font-size: calc(min(55px, 0.52 * var(--tile-fallback, 106px)));
  }
  .tile-16 {
    background: #f59563;
    color: #f9f6f2;
    font-size: calc(min(55px, 0.52 * var(--tile-fallback, 106px)));
  }
  .tile-32 {
    background: #f67c5f;
    color: #f9f6f2;
    font-size: calc(min(55px, 0.52 * var(--tile-fallback, 106px)));
  }
  .tile-64 {
    background: #f65e3b;
    color: #f9f6f2;
    font-size: calc(min(55px, 0.52 * var(--tile-fallback, 106px)));
  }

  .tile-128 {
    background: #edcf72;
    color: #f9f6f2;
    font-size: calc(min(45px, 0.43 * var(--tile-fallback, 106px)));
    box-shadow: 0 0 30px 10px rgba(243, 215, 116, 0.24) inset;
  }
  .tile-256 {
    background: #edcc61;
    color: #f9f6f2;
    font-size: calc(min(45px, 0.43 * var(--tile-fallback, 106px)));
    box-shadow: 0 0 30px 10px rgba(243, 215, 116, 0.32) inset;
  }
  .tile-512 {
    background: #edc850;
    color: #f9f6f2;
    font-size: calc(min(45px, 0.43 * var(--tile-fallback, 106px)));
    box-shadow: 0 0 30px 10px rgba(243, 215, 116, 0.4) inset;
  }

  .tile-1024 {
    background: #edc53f;
    color: #f9f6f2;
    font-size: calc(min(38px, 0.36 * var(--tile-fallback, 106px)));
    box-shadow: 0 0 30px 10px rgba(243, 215, 116, 0.48) inset;
  }
  .tile-2048 {
    background: #edc22e;
    color: #f9f6f2;
    font-size: calc(min(34px, 0.32 * var(--tile-fallback, 106px)));
    box-shadow: 0 0 30px 10px rgba(243, 215, 116, 0.56) inset;
  }

  .tile-4096,
  .tile-8192,
  .tile-16384,
  .tile-32768,
  .tile-65536 {
    background: #3c3a32;
    color: #f9f6f2;
    font-size: calc(min(32px, 0.3 * var(--tile-fallback, 106px)));
  }
</style>
