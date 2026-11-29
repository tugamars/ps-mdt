<script lang="ts">
	import { onMount } from "svelte";
	import { fetchNui } from "../../utils/fetchNui";
	import { isEnvBrowser } from "../../utils/misc";
	import { NUI_EVENTS } from "../../constants/nuiEvents";

	interface AwardConfig {
		id: number;
		name: string;
		description: string;
		icon: string;
		imageUrl?: string;
		displayOrder?: number;
		showOnProfile?: boolean;
		category: string;
		goalType: string;
		goalAmount: number;
	}

	const GOAL_TYPES = [
		{ value: "manual", label: "Manually assigned" },
		{ value: "reports", label: "Reports Filed" },
		{ value: "arrests", label: "Arrest Reports" },
		{ value: "cases", label: "Cases Worked" },
		{ value: "evidence", label: "Evidence Logged" },
		{ value: "bolos", label: "BOLOs Issued" },
		{ value: "warrants", label: "Warrants Issued" },
		{ value: "totalFined", label: "Total Fined ($)" },
		{ value: "totalMonths", label: "Months Sentenced" },
		{ value: "citations", label: "Citations Issued" },
	];

	const ICONS = [
		"description", "local_police", "folder", "inventory_2",
		"notification_important", "gavel", "payments", "schedule",
		"receipt_long", "military_tech", "shield", "star",
		"workspace_premium", "verified", "emoji_events",
	];

	let awards: AwardConfig[] = $state([]);
	let isLoading = $state(false);
	let isSubmitting = $state(false);
	let statusMessage: { text: string; type: "success" | "error" } | null = $state(null);
	let editingId: number | null = $state(null);

	let formName = $state("");
	let formDesc = $state("");
	let formIcon = $state("description");
	let formCategory = $state("");
	let formGoalType = $state("reports");
	let formDisplayOrder = $state<number | undefined>(1000);
	let formShowOnProfile = $state(true);
	let orderedAwards = $derived([...awards].sort((a, b) =>
		(a.displayOrder ?? 1000) - (b.displayOrder ?? 1000) || a.id - b.id,
	));
	let formGoalAmount = $state<number | undefined>(1);
    let formImageUrl = $state<string>();
    let imageFile = $state<File>();
    let removeImage = $state(false);
    let fileInput = $state<HTMLInputElement>();

    function clearImage() {
        imageFile = undefined;
        if (fileInput) fileInput.value = "";
    }

    function chooseImage(event: Event & { currentTarget: HTMLInputElement }) {
        const file = event.currentTarget.files?.[0];
        if (!file) return;
        if (!["image/png", "image/jpeg", "image/webp"].includes(file.type) || file.size > 256 * 1024) {
            showStatus("Choose a PNG, JPEG or WebP image up to 256 KB", "error");
            clearImage();
            return;
        }
        imageFile = file;
        removeImage = false;
    }

    function readImage(file: File): Promise<string> {
        return new Promise((resolve, reject) => {
            const reader = new FileReader();
            reader.onload = () => typeof reader.result === "string" ? resolve(reader.result) : reject(reader.error);
            reader.onerror = () => reject(reader.error);
            reader.readAsDataURL(file);
        });
    }

	function showStatus(text: string, type: "success" | "error" = "success") {
		statusMessage = { text, type };
		setTimeout(() => { statusMessage = null; }, 3000);
	}

	function resetForm() {
		formName = "";
		formDesc = "";
		formIcon = "description";
		formCategory = "";
		formGoalType = "reports";
		formDisplayOrder = 1000;
		formShowOnProfile = true;
		formGoalAmount = 1;
		editingId = null;
        formImageUrl = undefined;
        removeImage = false;
        clearImage();
	}

	function startEdit(award: AwardConfig) {
		editingId = award.id;
		formName = award.name;
		formDesc = award.description;
		formIcon = award.icon;
		formCategory = award.category;
		formGoalType = award.goalType;
		formDisplayOrder = award.displayOrder ?? 1000;
		formShowOnProfile = award.showOnProfile !== false;
		formGoalAmount = award.goalAmount;
        formImageUrl = award.imageUrl;
        removeImage = false;
        clearImage();
	}

	async function handleSave() {
		const name = formName.trim();
		const desc = formDesc.trim();
		const category = formCategory.trim();
		const goalAmount = formGoalType === "manual" ? 1 : formGoalAmount;
        if (isSubmitting) return;
        if (!name || !desc || !category || goalAmount === undefined || goalAmount < 1 || !Number.isInteger(goalAmount)) {
			showStatus("Fill in all fields", "error");
			return;
		}

		const displayOrder = formDisplayOrder;
		if (displayOrder === undefined || !Number.isInteger(displayOrder) || displayOrder < 0 || displayOrder > 999999) {
			showStatus("Display order must be a whole number from 0 to 999999", "error");
			return;
		}

		const payload = {
			id: editingId,
			name, description: desc, icon: formIcon,
			category, goalType: formGoalType, goalAmount, removeImage, displayOrder, showOnProfile: formShowOnProfile,
		};

		try {
			isSubmitting = true;
			const imageData = imageFile ? await readImage(imageFile) : undefined;
			if (isEnvBrowser()) {
				const imageUrl = imageData ?? (removeImage ? undefined : formImageUrl);
				if (editingId !== null) {
					const id = editingId;
					awards = awards.map(a => a.id === id ? { ...payload, id, imageUrl } : a);
				} else {
					awards = [...awards, { ...payload, id: Date.now(), imageUrl }];
				}
				resetForm();
				return;
			}
			const result = await fetchNui<{ success: boolean; message?: string }>(
				NUI_EVENTS.AWARDS.SAVE_AWARD, { ...payload, imageData }, { success: false }
			);
			if (result?.success) {
				showStatus(editingId ? "Award updated" : "Award created");
				resetForm();
				await loadAwards();
			} else {
				showStatus(result?.message || "Failed to save", "error");
			}
		} catch {
			showStatus("Failed to save award", "error");
		} finally {
			isSubmitting = false;
		}
	}

	async function handleDelete(award: AwardConfig) {
		if (isEnvBrowser()) {
			awards = awards.filter(a => a.id !== award.id);
			if (editingId === award.id) resetForm();
			return;
		}

		try {
			const result = await fetchNui<{ success: boolean }>(
				NUI_EVENTS.AWARDS.DELETE_AWARD, { id: award.id }, { success: false }
			);
			if (result?.success) {
				showStatus("Award deleted");
				if (editingId === award.id) resetForm();
				await loadAwards();
			} else {
				showStatus("Failed to delete", "error");
			}
		} catch {
			showStatus("Failed to delete award", "error");
		}
	}

	async function loadAwards() {
		if (isEnvBrowser()) return;
		try {
			isLoading = true;
			const response = await fetchNui<AwardConfig[]>(NUI_EVENTS.AWARDS.GET_AWARD_CONFIGS, {}, []);
			awards = Array.isArray(response) ? response : [];
		} catch {
			awards = [];
		} finally {
			isLoading = false;
		}
	}

	function getGoalTypeLabel(type: string): string {
		return GOAL_TYPES.find(t => t.value === type)?.label || type;
	}

	onMount(() => {
		if (isEnvBrowser()) {
			awards = [
				{ id: 1, name: "First Report", description: "File your first incident report", icon: "description", category: "Reports", goalType: "reports", goalAmount: 1 },
				{ id: 2, name: "50 Reports Filed", description: "File 50 incident reports", icon: "description", category: "Reports", goalType: "reports", goalAmount: 50 },
				{ id: 3, name: "100 Reports Filed", description: "File 100 incident reports", icon: "description", category: "Reports", goalType: "reports", goalAmount: 100 },
				{ id: 4, name: "First Arrest", description: "File your first arrest report", icon: "local_police", category: "Arrests", goalType: "arrests", goalAmount: 1 },
				{ id: 5, name: "50 Arrests", description: "File 50 arrest reports", icon: "local_police", category: "Arrests", goalType: "arrests", goalAmount: 50 },
				{ id: 6, name: "Case Worker", description: "Work on 25 cases", icon: "folder", category: "Cases", goalType: "cases", goalAmount: 25 },
				{ id: 7, name: "$100K Fined", description: "Fine citizens a total of $100,000", icon: "payments", category: "Fines", goalType: "totalFined", goalAmount: 100000 },
				{ id: 8, name: "10 Warrants Issued", description: "Issue 10 warrants", icon: "gavel", category: "Warrants", goalType: "warrants", goalAmount: 10 },
			];
			return;
		}
		loadAwards();
	});
</script>

<div class="awards-panel">
	{#if statusMessage}
		<div class="status-toast {statusMessage.type}">{statusMessage.text}</div>
	{/if}

	<div class="form-section">
		<div class="form-row">
			<input class="form-input name-input" type="text" placeholder="Award name..." bind:value={formName} maxlength="50" />
			<input class="form-input" type="text" placeholder="Category..." bind:value={formCategory} maxlength="25" />
			<select class="form-select" bind:value={formGoalType}>
				{#each GOAL_TYPES as gt}
					<option value={gt.value}>{gt.label}</option>
				{/each}
			</select>
			{#if formGoalType !== "manual"}
				<input class="form-input goal-input" type="number" min="1" bind:value={formGoalAmount} placeholder="Goal" />
			{/if}
		</div>
		<div class="form-row upload-row">
			<label title="Lower numbers appear first">
				Display order
				<input class="form-input order-input" type="number" min="0" max="999999" bind:value={formDisplayOrder} disabled={isSubmitting} />
			</label>
			<label>
				<input type="checkbox" bind:checked={formShowOnProfile} disabled={isSubmitting} />
				Show on profile
			</label>
		</div>
		<div class="form-row upload-row">
			{#if formImageUrl && !removeImage && !imageFile}
				<img class="award-image" src={formImageUrl} alt="Current award image" />
			{/if}
			<label>
				Award image
				<input bind:this={fileInput} type="file" accept="image/png,image/jpeg,image/webp" onchange={chooseImage} disabled={isSubmitting} />
			</label>
			{#if imageFile || (formImageUrl && !removeImage)}
				<button class="btn-cancel" disabled={isSubmitting} onclick={() => {
					removeImage = !imageFile;
					clearImage();
				}}>{imageFile ? "Clear selection" : "Remove image"}</button>
			{/if}
		</div>
		<div class="form-row">
			<input class="form-input desc-input" type="text" placeholder="Description..." bind:value={formDesc} maxlength="100" />
			<div class="icon-picker">
				{#each ICONS as icon}
					<button
						class="icon-btn"
						class:selected={formIcon === icon}
						onclick={() => (formIcon = icon)}
						title={icon}
					>
						<span class="material-icons">{icon}</span>
					</button>
				{/each}
			</div>
			<div class="form-actions">
				{#if editingId}
					<button class="btn-save" onclick={handleSave} disabled={isSubmitting}>Update</button>
					<button class="btn-cancel" onclick={resetForm} disabled={isSubmitting}>Cancel</button>
				{:else}
					<button class="btn-create" onclick={handleSave} disabled={!formName.trim() || !formDesc.trim() || !formCategory.trim() || isSubmitting}>
						{isSubmitting ? "..." : "+ Add"}
					</button>
				{/if}
			</div>
		</div>
	</div>

	{#if isLoading}
		<div class="empty-state">
			<div class="loading-spinner"></div>
			<p>Loading awards...</p>
		</div>
	{:else}
		<div class="awards-list">
			{#each orderedAwards as award (award.id)}
				<div class="award-row" class:editing={editingId === award.id}>
					{#if award.imageUrl}
						<img class="award-image" src={award.imageUrl} alt="" />
					{:else}
						<span class="material-icons row-icon">{award.icon}</span>
					{/if}
					<div class="row-info">
						<span class="row-name">{award.name}</span>
						<span class="row-desc">{award.description}</span>
					</div>
					<span class="row-category">{award.category}</span>
					<span class="row-goal">{getGoalTypeLabel(award.goalType)}{#if award.goalType !== "manual"}: {award.goalAmount.toLocaleString()}{/if}</span>
					<span class="row-goal" title="Display order">Order {award.displayOrder ?? 1000}</span>
					<span class="row-goal">{award.showOnProfile === false ? "Hidden on profile" : "Shown on profile"}</span>
					<div class="row-actions">
						<button class="action-btn edit-btn" onclick={() => startEdit(award)} disabled={isSubmitting} title="Edit">
							<span class="material-icons">edit</span>
						</button>
						<button class="action-btn delete-btn" onclick={() => handleDelete(award)} disabled={isSubmitting} title="Delete">
							<span class="material-icons">delete</span>
						</button>
					</div>
				</div>
			{:else}
				<div class="empty-state">No awards configured. Add one above.</div>
			{/each}
		</div>
	{/if}
</div>

<style>
	.awards-panel {
		display: flex;
		flex-direction: column;
		height: 100%;
		overflow: hidden;
	}

	.status-toast {
		padding: 6px 12px;
		font-size: 10px;
		font-weight: 500;
		flex-shrink: 0;
		margin: 8px 16px 0;
		border-radius: 3px;
	}

	.status-toast.success {
		background: rgba(16, 185, 129, 0.08);
		color: rgba(110, 231, 183, 0.8);
		border: 1px solid rgba(16, 185, 129, 0.1);
	}

	.status-toast.error {
		background: rgba(239, 68, 68, 0.08);
		color: rgba(252, 165, 165, 0.8);
		border: 1px solid rgba(239, 68, 68, 0.1);
	}

	.form-section {
		padding: 10px 16px;
		border-bottom: 1px solid rgba(255, 255, 255, 0.06);
		flex-shrink: 0;
		display: flex;
		flex-direction: column;
		gap: 6px;
	}

	.form-row {
		display: flex;
		align-items: center;
		gap: 6px;
	}

	.form-input {
		background: rgba(255, 255, 255, 0.03);
		border: 1px solid rgba(255, 255, 255, 0.06);
		border-radius: 3px;
		padding: 5px 8px;
		color: rgba(255, 255, 255, 0.8);
		font-size: 11px;
		min-width: 0;
	}

	.form-input:focus { outline: none; border-color: rgba(255, 255, 255, 0.12); }
	.form-input::placeholder { color: rgba(255, 255, 255, 0.2); }

	.name-input { flex: 1.5; }
	.desc-input { flex: 1; }
	.goal-input { width: 80px; }

	.form-select {
		padding: 5px 22px 5px 8px;
		font-size: 10px;
		background: rgba(255, 255, 255, 0.03);
		border: 1px solid rgba(255, 255, 255, 0.06);
		border-radius: 3px;
		color: rgba(255, 255, 255, 0.7);
		outline: none;
	}

	.icon-picker {
		display: flex;
		gap: 2px;
		flex-shrink: 0;
		flex-wrap: nowrap;
	}

	.icon-btn {
		width: 22px;
		height: 22px;
		display: flex;
		align-items: center;
		justify-content: center;
		border: 1px solid transparent;
		border-radius: 3px;
		background: transparent;
		cursor: pointer;
		padding: 0;
		color: rgba(255, 255, 255, 0.2);
		transition: all 0.1s;
	}

	.icon-btn:hover { color: rgba(255, 255, 255, 0.5); background: rgba(255, 255, 255, 0.03); }

	.icon-btn.selected {
		border-color: rgba(255, 255, 255, 0.15);
		color: rgba(255, 255, 255, 0.7);
		background: rgba(255, 255, 255, 0.05);
	}

	.icon-btn .material-icons { font-size: 13px; }

	.form-actions {
		display: flex;
		gap: 4px;
		flex-shrink: 0;
		margin-left: auto;
	}

	.btn-create, .btn-save {
		background: rgba(var(--accent-rgb), 0.06);
		border: 1px solid rgba(var(--accent-rgb), 0.1);
		border-radius: 3px;
		padding: 5px 16px;
		color: rgba(var(--accent-text-rgb), 0.7);
		font-size: 10px;
		font-weight: 600;
		cursor: pointer;
		white-space: nowrap;
	}

	.btn-create:hover:not(:disabled), .btn-save:hover:not(:disabled) {
		background: rgba(var(--accent-rgb), 0.12);
		color: rgba(var(--accent-text-rgb), 0.9);
	}

	.btn-create:disabled, .btn-save:disabled { opacity: 0.3; cursor: not-allowed; }

	.btn-cancel {
		background: transparent;
		border: 1px solid rgba(255, 255, 255, 0.06);
		border-radius: 3px;
		padding: 5px 8px;
		color: rgba(255, 255, 255, 0.4);
		font-size: 10px;
		font-weight: 500;
		cursor: pointer;
	}

	.btn-cancel:hover { background: rgba(255, 255, 255, 0.04); color: rgba(255, 255, 255, 0.6); }

	.awards-list {
		flex: 1;
		min-height: 0;
		overflow-y: auto;
	}

	.awards-list::-webkit-scrollbar { width: 4px; }
	.awards-list::-webkit-scrollbar-track { background: transparent; }
	.awards-list::-webkit-scrollbar-thumb { background: rgba(255, 255, 255, 0.06); border-radius: 2px; }

	.award-row {
		display: flex;
		align-items: center;
		gap: 10px;
		padding: 7px 16px;
		border-bottom: 1px solid rgba(255, 255, 255, 0.03);
		transition: background 0.1s;
	}

	.award-row:hover { background: rgba(255, 255, 255, 0.02); }
	.award-row.editing { background: rgba(var(--accent-rgb), 0.03); }

	.upload-row { min-height: 22px; font-size: 10px; }
	.upload-row label { display: flex; align-items: center; gap: 8px; }
	.upload-row input { font-size: inherit; max-width: 210px; }
	.order-input { width: 65px; }
	.award-image { width: 20px; height: 20px; object-fit: contain; flex-shrink: 0; }

	.row-icon {
		font-size: 16px;
		color: rgba(255, 255, 255, 0.25);
		flex-shrink: 0;
	}

	.row-info {
		flex: 1;
		min-width: 0;
		display: flex;
		flex-direction: column;
		gap: 1px;
	}

	.row-name {
		font-size: 11px;
		font-weight: 600;
		color: rgba(255, 255, 255, 0.75);
	}

	.row-desc {
		font-size: 10px;
		color: rgba(255, 255, 255, 0.25);
	}

	.row-category {
		font-size: 9px;
		font-weight: 600;
		color: rgba(255, 255, 255, 0.2);
		text-transform: uppercase;
		letter-spacing: 0.3px;
		padding: 2px 6px;
		background: rgba(255, 255, 255, 0.03);
		border-radius: 3px;
		flex-shrink: 0;
	}

	.row-goal {
		font-size: 10px;
		color: rgba(255, 255, 255, 0.25);
		flex-shrink: 0;
		white-space: nowrap;
	}

	.row-actions {
		display: flex;
		gap: 2px;
		opacity: 0;
		transition: opacity 0.1s;
		flex-shrink: 0;
	}

	.award-row:hover .row-actions { opacity: 1; }

	.action-btn {
		background: none;
		border: none;
		color: rgba(255, 255, 255, 0.35);
		cursor: pointer;
		padding: 3px;
		border-radius: 3px;
		display: flex;
		align-items: center;
		transition: all 0.1s;
	}

	.action-btn .material-icons { font-size: 13px; }

	.action-btn.edit-btn:hover { color: rgba(var(--accent-text-rgb), 0.7); background: rgba(var(--accent-rgb), 0.08); }
	.action-btn.delete-btn:hover { color: rgba(252, 165, 165, 0.7); background: rgba(239, 68, 68, 0.08); }

	.empty-state {
		display: flex;
		flex-direction: column;
		align-items: center;
		justify-content: center;
		min-height: 200px;
		color: rgba(255, 255, 255, 0.25);
		font-size: 11px;
	}

	.loading-spinner {
		width: 20px;
		height: 20px;
		border: 2px solid rgba(255, 255, 255, 0.06);
		border-left: 2px solid rgba(var(--accent-rgb), 0.4);
		border-radius: 50%;
		animation: spin 0.8s linear infinite;
		margin-bottom: 8px;
	}

	@keyframes spin {
		0% { transform: rotate(0deg); }
		100% { transform: rotate(360deg); }
	}
</style>
