<script lang="ts">
    import { createEventDispatcher } from "svelte";
    import { leaderBoard } from "../smart_contract";

    export let open = false;

    const dispatch = createEventDispatcher();
    const close = () => dispatch("close");

    const formatTime = (secs: number) => {
        const m = Math.floor(secs / 60);
        const s = Math.floor(secs % 60);
        return `${m}:${s.toString().padStart(2, "0")}`;
    };

    const short = (addr: string) =>
        addr?.length > 12 ? `${addr.slice(0, 6)}…${addr.slice(-4)}` : addr;

    const onWindowKeyDown = (e: KeyboardEvent) => {
        if (!open) return;
        if (e.key === "Escape") {
            e.preventDefault();
            close();
        }
    };
</script>

<svelte:window on:keydown={onWindowKeyDown} />

{#if open}
    <div
        class="overlay"
        role="presentation"
        on:click={(e) => e.currentTarget === e.target && close()}
    >
        <section
            class="modal"
            role="dialog"
            aria-modal="true"
            aria-labelledby="lb-title"
        >
            <header class="modal__hdr">
                <h2 id="lb-title">Leaderboard</h2>
                <button
                    class="icon-btn"
                    aria-label="Close leaderboard"
                    on:click={close}
                >
                    ✕
                </button>
            </header>

            {#if $leaderBoard?.length}
                <div class="table-wrap">
                    <table class="lb-table">
                        <thead>
                            <tr>
                                <th>#</th>
                                <th>Player</th>
                                <th>Max tile</th>
                                <th>Time</th>
                                <th>Account</th>
                            </tr>
                        </thead>
                        <tbody>
                            {#each $leaderBoard as row, i}
                                <tr>
                                    <td class="rank">
                                        {#if i === 0}🥇{:else if i === 1}🥈{:else if i === 2}🥉{:else}{i +
                                                1}{/if}
                                    </td>
                                    <td class="name" title={row.name || "—"}
                                        >{row.name || "—"}</td
                                    >
                                    <td class="tile">{row.max_tile}</td>
                                    <td class="time"
                                        >{formatTime(row.elapsed_time)}</td
                                    >
                                    <td class="account" title={row.owner}
                                        >{short(row.owner)}</td
                                    >
                                </tr>
                            {/each}
                        </tbody>
                    </table>
                </div>
            {:else}
                <div class="empty">No scores yet. Be the first one!</div>
            {/if}

            <footer class="modal__ftr">
                <button class="btn" on:click={close}>Back to game</button>
            </footer>
        </section>
    </div>
{/if}

<style>
    .overlay {
        position: fixed;
        inset: 0;
        background: rgba(34, 28, 23, 0.45);
        backdrop-filter: blur(2px);
        display: grid;
        place-items: center;
        padding: 16px;
        z-index: 1000;
    }

    .modal {
        width: min(820px, 100%);
        background: var(--bg);
        color: var(--text);
        border-radius: 8px;
        box-shadow: 0 15px 60px rgba(0, 0, 0, 0.2);
        display: grid;
        grid-template-rows: auto 1fr auto;
        max-height: min(80vh, 900px);
        overflow: hidden;
    }

    .modal__hdr {
        display: grid;
        grid-template-columns: 1fr auto;
        align-items: center;
        padding: 14px 16px;
        border-bottom: 1px solid #e9e1d9;
    }
    .modal__hdr h2 {
        margin: 0;
        font-size: 22px;
        letter-spacing: 0.3px;
    }

    .icon-btn {
        background: transparent;
        border: none;
        font-size: 18px;
        line-height: 1;
        cursor: pointer;
        color: var(--text);
        padding: 6px 8px;
    }

    .table-wrap {
        overflow: auto;
    }

    .lb-table {
        width: 100%;
        border-collapse: collapse;
        font-family: var(--font);
    }
    .lb-table thead th {
        position: sticky;
        top: 0;
        background: #f7f2ea;
        color: #5b524a;
        text-align: left;
        font-size: 12px;
        letter-spacing: 0.4px;
        padding: 10px 14px;
        border-bottom: 1px solid #e9e1d9;
        z-index: 1;
    }
    .lb-table tbody td {
        padding: 10px 14px;
        border-bottom: 1px solid #eee4da60;
        font-weight: 600;
    }
    .rank {
        width: 56px;
        text-align: center;
    }
    .name {
        max-width: 260px;
        overflow: hidden;
        text-overflow: ellipsis;
        white-space: nowrap;
    }
    .tile {
        width: 110px;
    }
    .time {
        width: 110px;
    }
    .account {
        max-width: 160px;
        overflow: hidden;
        text-overflow: ellipsis;
        white-space: nowrap;
    }

    .empty {
        display: grid;
        place-items: center;
        padding: 28px;
        color: #8a8076;
        font-weight: 600;
    }

    .modal__ftr {
        padding: 12px 16px;
        border-top: 1px solid #e9e1d9;
        display: grid;
        justify-content: end;
    }

    .btn {
        background: var(--accent);
        border-radius: 3px;
        padding: 10px 18px;
        color: #f9f6f2;
        border: none;
        font-weight: 700;
        cursor: pointer;
        transition:
            transform 0.06s ease,
            filter 0.06s ease;
    }
    .btn:hover {
        filter: brightness(1.04);
    }
    .btn:active {
        transform: translateY(1px);
    }
</style>
