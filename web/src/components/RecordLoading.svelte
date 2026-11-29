<script lang="ts">
	let { message = "Loading record…" }: { message?: string } = $props();
</script>

<div class="record-loading" role="status">{message}</div>

<style>
	.record-loading {
		padding: 16px;
		text-align: center;
		font-size: 12px;
		color: var(--secondary-text, #a1a1aa);
	}
</style>
