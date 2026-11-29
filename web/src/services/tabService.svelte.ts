import type { ComponentId, MDTTab } from "../constants";
import { TAB_TO_COMPONENT_MAP } from "../constants";
import { SECURITY_CONFIG } from "../config/security";
import { globalNotifications } from "./notificationService.svelte";
import { moduleService } from "./moduleService.svelte";
import type { TabInstance } from "../interfaces/IMDT";
import {
	loadInstancesFromStorage,
	saveInstancesToStorage,
	validateSerializableData,
	validateInstanceCreation,
	validateTab,
} from "../utils/tabValidation";

export type RecordTab = "Reports" | "Cases" | "PPR" | "FTO" | "IA"
	| "Citizens" | "Weapons" | "Evidence" | "BOLOs" | "Court Cases" | "Court Orders" | "Warrant Review" | "Legal Documents";

export function createTabService() {
	let activeTab = $state<MDTTab>("Dashboard");
	let instances = $state<TabInstance[]>([]);

	// Load from localStorage on creation, preserving each instance's last tab
	instances = loadInstancesFromStorage();
	if (instances.length) {
		let hasActive = false;
		for (const instance of instances) {
			if (instance.isActive) {
				if (hasActive) {
					instance.isActive = false;
				} else {
					hasActive = true;
					activeTab = instance.currentTab || "Dashboard";
				}
			}
		}
		if (!hasActive) {
			instances[0].isActive = true;
			activeTab = instances[0].currentTab || "Dashboard";
		}
	}

	// Initialize with default instance if none exist
	$effect(() => {
		if (instances.length === 0) {
			instances.push({
				id: "instance-1" as ComponentId,
				instanceName: "Instance 1",
				currentTab: "Dashboard",
				isActive: true,
				data: undefined,
			});
		}
	});

	// Auto-save to localStorage when instances change
	$effect(() => {
		saveInstancesToStorage(instances);
	});

	return {
		get activeTab() {
			return activeTab;
		},

		get instances(): TabInstance[] {
			return instances;
		},

		setActiveTab(tab: MDTTab): void {
			activeTab = tab;
		},

		getActiveComponent(): ComponentId {
			try {
				// Get the active instance and return its current tab component
				const activeInstance = this.getActiveInstance();
				if (activeInstance) {
					const componentId = TAB_TO_COMPONENT_MAP[
						activeInstance.currentTab as keyof typeof TAB_TO_COMPONENT_MAP
					] as ComponentId | undefined;
					if (!componentId && moduleService.getTabByName(activeInstance.currentTab)) {
						return "module_page";
					}
					if (!componentId) {
						console.warn(
							`MDT: Unknown tab '${activeInstance.currentTab}', using Dashboard`,
						);
						return TAB_TO_COMPONENT_MAP["Dashboard"];
					}
					return componentId;
				}
				// Fallback to global active tab if no instance is active
				const fallbackComponent = TAB_TO_COMPONENT_MAP[activeTab];
				if (!fallbackComponent) {
					console.warn(
						`MDT: Unknown tab '${activeTab}', using Dashboard`,
					);
					return TAB_TO_COMPONENT_MAP["Dashboard"];
				}
				return fallbackComponent;
			} catch (error) {
				console.error("MDT: Error getting component:", error);
				return TAB_TO_COMPONENT_MAP["Dashboard"];
			}
		},

		// Set the current tab for a specific instance
		setInstanceTab(instanceId: ComponentId, tab: MDTTab): void {
			if (!validateTab(tab)) {
				return;
			}

			const instance = instances.find(
				(instance) => instance.id === instanceId,
			);
			if (instance) {
				instance.currentTab = tab;
				if (instance.data?.record && instance.data.record.tab !== tab) {
					delete instance.data.record;
				}
			} else {
				console.warn(`MDT: Instance '${instanceId}' not found`);
			}
		},

		// Get the current tab for a specific instance
		getInstanceTab(instanceId: ComponentId): MDTTab | undefined {
			const instance = instances.find(
				(instance) => instance.id === instanceId,
			);
			return instance?.currentTab;
		},

		// Get the current tab for the active instance
		getActiveInstanceTab(): MDTTab {
			const activeInstance = this.getActiveInstance();
			return activeInstance?.currentTab || activeTab;
		},

		openRecord(tab: RecordTab, recordId: number): void {
			if (!Number.isSafeInteger(recordId) || recordId <= 0) return;
			this.openRoute(tab, recordId);
		},

		openRoute(tab: MDTTab, recordId?: number | string): boolean {
			if (!validateTab(tab)) return false;
			if (typeof recordId === "number" && (!Number.isSafeInteger(recordId) || recordId <= 0)) return false;
			if (typeof recordId === "string" && !recordId.trim()) return false;
			if (instances.length >= SECURITY_CONFIG.MAX_INSTANCES) {
				globalNotifications.error(`Maximum ${SECURITY_CONFIG.MAX_INSTANCES} tabs allowed`);
				return false;
			}

			const timestamp = Date.now();
			let instanceId = `instance-${timestamp}` as ComponentId;
			for (let suffix = 1; this.hasInstance(instanceId); suffix++) {
				instanceId = `instance-${timestamp}-${suffix}` as ComponentId;
			}
			const instanceName = recordId === undefined ? `Instance ${instances.length + 1}` : tab;
			const data = recordId === undefined ? undefined : { record: { tab, id: recordId } };
			this.addInstance(instanceId, instanceName, data, tab);
			return true;
		},

		navigate(tab: MDTTab): void {
			const active = this.getActiveInstance();
			if (active) this.setInstanceTab(active.id, tab);
			else this.setActiveTab(tab);
		},

		openInNewTab(event: MouseEvent, tab: MDTTab, recordId?: number | string): void {
			event.preventDefault();
			event.stopPropagation();
			this.openRoute(tab, recordId);
		},

		recordLink(tab: MDTTab, id: number | string, select: () => void) {
			return {
				onclick: () => {
					this.rememberRecord(tab, id);
					select();
				},
				oncontextmenu: (event: MouseEvent) => this.openInNewTab(event, tab, id),
			};
		},

		rememberRecord(tab: MDTTab, id: number | string): void {
			const instance = this.getActiveInstance();
			if (instance?.currentTab === tab) {
				instance.data ??= {};
				instance.data.record = { tab, id };
			}
		},

		getActiveRecordId(tab: RecordTab): number | undefined {
			const instance = this.getActiveInstance();
			if (instance?.currentTab !== tab) return;
			const record = instance.data?.record;
			if (record?.tab !== tab) return;
			const id = record.id;
			return typeof id === "number" && Number.isSafeInteger(id) && id > 0 ? id : undefined;
		},

		getActiveTextRecordId(tab: MDTTab): string | undefined {
			const instance = this.getActiveInstance();
			const record = instance?.data?.record;
			if (instance?.currentTab === tab && record?.tab === tab && typeof record.id === "string") {
				return record.id;
			}
		},

		clearActiveRecord(tab: MDTTab): void {
			const instance = this.getActiveInstance();
			if (instance?.currentTab === tab && instance.data?.record?.tab === tab) delete instance.data.record;
		},

		addInstance(id: ComponentId, instanceName: string, data?: any, currentTab: MDTTab = "Dashboard"): void {
			// Security validation first
			if (!validateInstanceCreation(id, instanceName)) {
				return;
			}

			// Check if instance already exists
			const existingInstance = instances.find(
				(instance) => instance.id === id,
			);
			if (existingInstance) {
				// If it exists, just make it active
				this.setActiveInstance(id);
				return;
			}

			// Validate and clean data if provided
			const validatedData = validateSerializableData(data);

			// Deactivate all other instances
			instances.forEach((instance) => (instance.isActive = false));

			const newInstance: TabInstance = {
				id,
				instanceName,
				currentTab,
				isActive: true,
				data: validatedData,
			};

			instances.push(newInstance);
		},

		removeInstance(id: ComponentId): void {
			const instanceIndex = instances.findIndex(
				(instance) => instance.id === id,
			);
			if (instanceIndex === -1) {
				console.warn(`MDT: Instance '${id}' not found`);
				return;
			}

			const removedInstance = instances[instanceIndex];
			instances.splice(instanceIndex, 1);

			// If we removed the active instance, activate another one
			if (removedInstance.isActive && instances.length > 0) {
				// Activate the instance to the left, or the first instance if we removed the first one
				const newActiveIndex = Math.max(0, instanceIndex - 1);
				instances[newActiveIndex].isActive = true;
			}
		},

		setActiveInstance(id: ComponentId): void {
			const targetInstance = instances.find(
				(instance) => instance.id === id,
			);
			if (!targetInstance) {
				console.warn(`MDT: Instance '${id}' not found`);
				return;
			}

			instances.forEach((instance) => {
				instance.isActive = instance.id === id;
			});
		},

		getActiveInstance(): TabInstance | undefined {
			return instances.find((instance) => instance.isActive);
		},

		hasInstance(id: ComponentId): boolean {
			return instances.some((instance) => instance.id === id);
		},

		updateInstanceName(id: ComponentId, instanceName: string): void {
			const instance = instances.find((instance) => instance.id === id);
			if (instance) {
				instance.instanceName = instanceName;
			} else {
				console.warn(`MDT: Instance '${id}' not found`);
			}
		},

		updateInstanceData(id: ComponentId, data: any): void {
			// Validate and clean data if provided
			const validatedData = validateSerializableData(data);

			const instance = instances.find((instance) => instance.id === id);
			if (instance) {
				instance.data = validatedData;
			} else {
				console.warn(`MDT: Instance '${id}' not found`);
			}
		},

		getInstanceData(id: ComponentId): any {
			const instance = instances.find((instance) => instance.id === id);
			return instance?.data;
		},

		clearAll(): void {
			instances.length = 0;
		},
	};
}

export type TabService = ReturnType<typeof createTabService>;

// Re-export TabInstance for convenience
export type { TabInstance } from "../interfaces/IMDT";
