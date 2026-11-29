import type { JobType } from "../interfaces/IUser";

export type ManagementView = "activity" | "bulletins" | "permissions" | "tracking" | "tags" | "jailfines" | "templates" | "awards" | "licenses" | "colors" | "sop" | "visibility" | "fto";

const EMS_HIDDEN_TABS: ManagementView[] = ["jailfines", "tracking", "awards"];
const DOJ_HIDDEN_TABS: ManagementView[] = ["bulletins", "jailfines", "tracking", "licenses", "awards", "colors", "sop", "visibility", "fto", "tags", "templates"];

const allTabs: { key: ManagementView; label: string; permission?: string }[] = [
	{ key: "bulletins", label: "Bulletins", permission: "management_bulletins" },
	{ key: "activity", label: "Activity", permission: "management_activity" },
	{ key: "permissions", label: "Permissions", permission: "management_permissions" },
	{ key: "tags", label: "Tags", permission: "management_tags" },
	{ key: "jailfines", label: "Jail / Fines", permission: "management_settings" },
	{ key: "tracking", label: "Tracking", permission: "management_tracking" },
	{ key: "templates", label: "Templates", permission: "management_settings" },
	{ key: "licenses", label: "Licenses", permission: "management_settings" },
	{ key: "awards", label: "Awards", permission: "management_settings" },
	{ key: "colors", label: "Colors", permission: "management_settings" },
	{ key: "sop", label: "SOP", permission: "sop_manage" },
	{ key: "fto", label: "FTO", permission: "fto_manage" },
	{ key: "visibility", label: "Visibility", permission: "management_permissions" },
];

export function getManagementTabs(jobType?: JobType) {
	if (jobType === "ems") return allTabs.filter(tab => !EMS_HIDDEN_TABS.includes(tab.key));
	if (jobType === "doj") return allTabs.filter(tab => !DOJ_HIDDEN_TABS.includes(tab.key));
	return allTabs;
}
