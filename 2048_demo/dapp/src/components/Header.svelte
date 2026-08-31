<script lang="ts">
	import { onMount, createEventDispatcher } from "svelte";
	import { BeaconWallet } from "@taquito/beacon-wallet";
	import { NetworkType } from "@ecadlabs/beacon-types";
	import { InMemorySigner } from "@taquito/signer";
	import { b58Encode, PrefixV2 } from "@taquito/utils";
	import { generateKeyPair } from "@stablelib/ed25519";
	import {
		playerBalance,
		playerSigner,
		setNetwork,
		setWalletAddress,
		setPlayerName,
		getPlayerName,
		getToolkit,
		playerBest,
		playerScore,
		rpcUrl,
		busy,
		waitForOperation,
		revealPlayer,
		selectedNetwork,
	} from "../smart_contract";
	import { logError } from "../error";
	import type { NetworkChoice } from "../smart_contract";

	let wallet: BeaconWallet | undefined;
	let walletAddress: string | undefined;
	let playerName = "";

	const beaconNetwork = () => {
		if ($selectedNetwork === "Ghostnet")
			return { type: NetworkType.GHOSTNET } as const;
		return {
			type: NetworkType.CUSTOM,
			name: "Tezlink",
			rpcUrl: rpcUrl(),
		} as const;
	};

	// Connect once, then we "lock in"
	const connectWallet = async () => {
		if (wallet) return;
		busy.set(true);
		const Tezos = getToolkit();
		try {
			console.log("Beacon network:", beaconNetwork());
			const newWallet = new BeaconWallet({
				name: "2048",
				network: beaconNetwork(),
				enableMetrics: false,
			});
			await newWallet.requestPermissions().catch((e) => {
				logError(e, "connectWallet.requestPermissions");
				throw e;
			});
			walletAddress = await newWallet.getPKH().catch((e) => {
				logError(e, "connectWallet.getPKH");
				throw e;
			});
			wallet = newWallet;
			Tezos.setWalletProvider(wallet);
			setWalletAddress(walletAddress);
		} catch (error) {
			logError(error, "connectWallet");
		}
		busy.set(false);
	};

	const handleNetworkChange = (e: Event) => {
		if (wallet) return; // locked after connect
		try {
			const sel = (e.target as HTMLSelectElement).value as NetworkChoice;
			setNetwork(sel);
		} catch (error) {
			logError(error, "handleNetworkChange");
		}
	};

	const insertCoin = async () => {
		busy.set(true);
		const Tezos = getToolkit();
		let signer = $playerSigner;
		try {
			if (!signer) {
				const { secretKey } = generateKeyPair();
				const playerSk = b58Encode(
					secretKey,
					PrefixV2.Ed25519SecretKey,
				);
				signer = await InMemorySigner.fromSecretKey(playerSk).catch(
					(e) => {
						logError(e, "insertCoin.fromSecretKey");
						throw e;
					},
				);
				playerSigner.set(signer);
			}
			const playerAddress = await signer.publicKeyHash().catch((e) => {
				logError(e, "insertCoin.publicKeyHash");
				throw e;
			});
			const op = await Tezos.wallet
				.transfer({ to: playerAddress, amount: 10 })
				.send()
				.catch((e) => {
					logError(e, "insertCoin.transfer.send");
					throw e;
				});
			await waitForOperation(op.opHash).catch((e) => {
				logError(e, "insertCoin.waitForOperation");
				throw e;
			});
			await revealPlayer(signer).catch((e) => {
				logError(e, "insertCoin.revealPlayer");
				throw e;
			});
			const bal = await Tezos.tz.getBalance(playerAddress).catch((e) => {
				logError(e, "insertCoin.getBalance");
				throw e;
			});
			playerBalance.set(bal);
		} catch (error) {
			logError(error, "insertCoin");
		}
		busy.set(false);
	};

	const dispatch = createEventDispatcher();
	const handleNewGameClick = () => dispatch("click");
	const handleShowLeaderboardClick = () => dispatch("showLeaderboard");

	function onNameInput(e: Event) {
		if (wallet) return;
		const target = e.target as HTMLInputElement;
		setPlayerName(target.value);
		playerName = target.value;
	}

	onMount(() => {
		playerName = getPlayerName();
		playerBest.set({ max_tile: 0, elapsed_time: 0 });
		playerScore.set({ max_tile: 0, elapsed_time: 0 });
	});

	$: balanceTez = $playerBalance
		? $playerBalance.div(1_000_000).toFixed(6)
		: null;

	const formatTime = (secs: number) => {
		const m = Math.floor(secs / 60);
		const s = Math.floor(secs % 60);
		return `${m}:${s.toString().padStart(2, "0")}`;
	};
</script>

<div class="header">
	<div class="row row--network">
		<label class="sr-only" for="network">Network</label>
		<select
			id="network"
			class="dropdown"
			on:change={handleNetworkChange}
			bind:value={$selectedNetwork}
			aria-label="Network"
			disabled={!!wallet}
		>
			<option value="Tezlink">Tezlink</option>
			<option value="Ghostnet">Ghostnet</option>
		</select>
	</div>

	<div class="row row--name">
		<input
			class={`name-input ${wallet ? "connected" : ""}`}
			type="text"
			placeholder="Enter player name"
			bind:value={playerName}
			on:input={onNameInput}
			aria-label="Player name"
			disabled={!!wallet}
		/>
	</div>

	<div class="row row--buttons">
		<!-- No more Disconnect; after connect we just freeze it -->
		<button class="btn" on:click={connectWallet} disabled={!!wallet}>
			{wallet ? "Wallet connected" : "Connect wallet"}
		</button>

		<button class="btn" on:click={insertCoin} disabled={!wallet}>
			Insert coin
		</button>

		<button
			class="btn"
			on:click={handleNewGameClick}
			disabled={!$playerBalance || $playerBalance?.isZero()}
		>
			New Game
		</button>

		<button class="btn" on:click={handleShowLeaderboardClick}>
			Leaderboard
		</button>
	</div>

	<div class="row row--scores">
		<div class="box">
			<div class="text">BALANCE</div>
			<div class="value">{balanceTez ? `${balanceTez} ꜩ` : "— ꜩ"}</div>
		</div>

		<div class="box">
			<div class="text">BEST</div>
			<div class="value">{$playerBest ? $playerBest.max_tile : 0}</div>
			<div class="subvalue">
				{$playerBest ? formatTime($playerBest.elapsed_time) : "0:00"}
			</div>
		</div>

		<div class="box">
			<div class="text">SCORE</div>
			<div class="value">{$playerScore ? $playerScore.max_tile : 0}</div>
			<div class="subvalue">
				{$playerScore ? formatTime($playerScore.elapsed_time) : "0:00"}
			</div>
		</div>
	</div>
</div>

<style>
	:global(:root) {
		--control-h: 55px; /* unified control height */
	}

	.sr-only {
		position: absolute !important;
		width: 1px;
		height: 1px;
		padding: 0;
		margin: -1px;
		overflow: hidden;
		clip: rect(0, 0, 0, 0);
		white-space: nowrap;
		border: 0;
	}

	.header {
		width: 100%;
		display: grid;
		grid-auto-rows: min-content;
		gap: 12px;
		color: var(--text);
		font-family: var(--font);
	}

	.row {
		width: 100%;
	}

	.row--network {
		display: grid;
		grid-template-columns: max-content;
		align-items: center;
		justify-items: start;
	}

	.row--name {
		display: grid;
		grid-template-columns: 1fr;
	}

	.row--buttons {
		display: grid;
		grid-template-columns: repeat(4, 1fr);
		gap: 10px;
		align-items: stretch;
	}

	.row--scores {
		display: grid;
		grid-template-columns: repeat(3, 1fr);
		gap: 10px;
		align-items: stretch;
	}

	.dropdown {
		min-width: 200px;
		height: var(--control-h);
		padding: 0 14px;
		background: #f3efe6;
		color: #3c3a37;
		border: 1px solid #d8d0c8;
		border-radius: 3px;
		outline: none;
		appearance: none;
		font-weight: 600;
		line-height: var(--control-h);
		position: relative;
		background-image: linear-gradient(45deg, transparent 50%, #8f7a66 50%),
			linear-gradient(135deg, #8f7a66 50%, transparent 50%),
			linear-gradient(to right, #d8d0c8, #d8d0c8);
		background-position:
			calc(100% - 22px) 50%,
			calc(100% - 16px) 50%,
			calc(100% - 2.2em) 50%;
		background-size:
			6px 6px,
			6px 6px,
			1px 55%;
		background-repeat: no-repeat;
	}
	.dropdown:focus {
		box-shadow: 0 0 0 3px rgba(143, 122, 102, 0.2);
		border-color: #b9ab9e;
	}
	.dropdown:disabled {
		opacity: 0.6;
		cursor: not-allowed;
	}

	.btn {
		background: var(--accent);
		border-radius: 3px;
		padding: 0 18px;
		color: #f9f6f2;
		display: inline-flex;
		align-items: center;
		justify-content: center;
		border: none;
		font-weight: 700;
		height: var(--control-h);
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
	.btn:disabled {
		opacity: 0.5;
		cursor: not-allowed;
	}

	.name-input {
		width: 100%;
		border: 1px solid #d8d0c8;
		border-radius: 3px;
		padding: 0 12px;
		height: var(--control-h);
		background: #faf7f3;
		color: #3c3a37;
		outline: none;
	}
	.name-input::placeholder {
		color: rgba(60, 58, 55, 0.45);
	}
	.name-input.connected {
		background: #e3ddd7;
		border-color: #c8bfb6;
	}
	.name-input:disabled {
		opacity: 0.6;
		cursor: not-allowed;
	}

	.box {
		display: flex;
		flex-direction: column;
		justify-content: center;
		background-color: var(--board);
		padding: 12px 18px;
		font-weight: 700;
		border-radius: 3px;
		color: #fff;
		text-align: center;
		min-height: var(--control-h);
	}
	.text {
		font-size: 12px;
		color: #eee4da;
		letter-spacing: 0.4px;
	}
	.value {
		font-size: 26px;
		line-height: 1.1;
	}
	.subvalue {
		font-size: 12px;
		color: #eee4da;
		margin-top: 2px;
	}

	@media (max-width: 520px) {
		.row--buttons,
		.row--scores {
			grid-template-columns: 1fr;
		}
		.dropdown {
			min-width: 0;
			width: 100%;
		}
	}
</style>
