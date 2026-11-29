<script lang="ts">
	import { onMount } from "svelte";
	import { NUI_EVENTS } from "../constants/nuiEvents";
	import { globalNotifications } from "../services/notificationService.svelte";
	import { fetchNui } from "../utils/fetchNui";

	let { citizenid, onassignment }: { citizenid: string; onassignment: (citizenid: string) => void } = $props();

	interface OfficerAward {
		id: number;
		name: string;
		icon: string;
		imageUrl?: string;
		assigned: boolean;
	}

	let awards = $state<OfficerAward[]>([]);
	let search = $state("");
	let loading = $state(true);
	let error = $state("");
	let saving = $state<number>();
	let matchingAwards = $derived(awards.filter(award => award.name.toLowerCase().includes(search.trim().toLowerCase())));

	async function loadAwards() {
		loading = true;
		error = "";
		try {
			const response = await fetchNui<{ success: boolean; message?: string; awards?: OfficerAward[] }>(
				NUI_EVENTS.ROSTER.GET_OFFICER_AWARDS, { citizenid }, { success: true, awards: [] },
			);
			if (!response.success) {
				error = response.message || "Failed to load awards";
				return;
			}
			awards = Array.isArray(response.awards) ? response.awards : [];
		} catch {
			error = "Failed to load awards";
		} finally {
			loading = false;
		}
	}

	async function setAward(award: OfficerAward) {
		saving = award.id;
		const assigned = !award.assigned;
		try {
			const response = await fetchNui<{ success: boolean; message?: string }>(
				NUI_EVENTS.ROSTER.SET_OFFICER_AWARD,
				{ citizenid, awardId: award.id, assigned }, { success: true },
			);
			if (!response.success) {
				globalNotifications.error(response.message || "Failed to update award");
				return;
			}
			award.assigned = assigned;
			onassignment(citizenid);
			globalNotifications.success(assigned ? "Award assigned" : "Award revoked");
		} catch {
			globalNotifications.error("Failed to update award");
		} finally {
			saving = undefined;
		}
	}

	onMount(() => { void loadAwards(); });
</script>

<div class="officer-awards">
	{#if loading}
		<p>Loading awards…</p>
	{:else if error}
		<p>{error} <button onclick={loadAwards}>Retry</button></p>
	{:else if awards.length === 0}
		<p>No manual awards configured.</p>
	{:else}
		<input type="search" aria-label="Search manual awards" placeholder="Search manual awards…" bind:value={search} />
		<div class="award-list">
			{#each matchingAwards as award (award.id)}
				<div class="award-row">
					{#if award.imageUrl}
						<img src={award.imageUrl} alt="" />
					{:else}
						<span class="material-icons" aria-hidden="true">{award.icon}</span>
					{/if}
					<span class="award-name">{award.name}</span>
					{#if award.assigned}<span class="assigned">Assigned</span>{/if}
					<button disabled={saving !== undefined} onclick={() => setAward(award)}>
						{saving === award.id ? "Saving…" : award.assigned ? "Revoke" : "Assign"}
					</button>
				</div>
			{:else}
				<p>No matching awards.</p>
			{/each}
		</div>
	{/if}
</div>

<style>
	.officer-awards { font-size: 11px; }
	input, button {
		color: inherit;
		background: rgba(255, 255, 255, 0.04);
		border: 1px solid rgba(255, 255, 255, 0.1);
		border-radius: 3px;
		padding: 4px 8px;
		font: inherit;
	}
	input { width: 100%; margin-bottom: 6px; }
	button { cursor: pointer; }
	button:hover:not(:disabled) { background: rgba(255, 255, 255, 0.1); }
	button:disabled { opacity: 0.6; cursor: default; }
	.award-list { max-height: 180px; overflow-y: auto; }
	.award-row {
		display: flex;
		align-items: center;
		gap: 8px;
		padding: 4px 0;
		border-bottom: 1px solid rgba(255, 255, 255, 0.06);
	}
	.award-name { flex: 1; min-width: 0; overflow-wrap: anywhere; }
	.assigned { color: rgba(var(--accent-text-rgb), 0.8); font-size: 10px; }
	img { width: 20px; height: 20px; object-fit: contain; }
	.material-icons { font-size: 16px; width: 20px; text-align: center; }
</style>
