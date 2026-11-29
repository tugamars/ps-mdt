import type { AuthService } from "../services/authService.svelte";
import type { ModuleTab } from "../services/moduleService.svelte";
import { getManagementTabs } from "../constants/managementTabs";

/**
 * Maps page IDs to the permissions required to view them.
 * If any one of the listed permissions is present, access is granted.
 * Pages without an access rule are available to the jobs that list them.
 */
const PAGE_PERMISSIONS: Record<string, string[]> = {
	citizens: ["citizens_search"],
	bolos: ["bolos_view", "bolos_create"],
	vehicles: ["vehicles_search"],
	weapons: ["weapons_search"],
	cases: ["cases_view", "cases_create"],
	evidence: ["evidence_view", "evidence_create"],
	reports: ["reports_view", "reports_create"],
	warrants: ["warrants_view", "warrants_issue"],
	warrant_review: ["warrants_review", "warrants_approve"],
	charges: ["charges_view", "charges_edit", "charges_manage"],
	cameras: ["cameras_view"],
	bodycams: ["bodycams_view"],
	ia: ["ia_view"],
	sop: ["sop_view", "sop_manage"],
	settings: ["management_settings"],
};

const DOJ_SHARED_PAGES = ["reports", "citizens", "cases", "evidence", "charges"];

export function canAccessPage(authService: AuthService, pageId: string, moduleTab?: ModuleTab): boolean {
	if (pageId === "management") {
		return getManagementTabs(authService.jobType).some(tab =>
			!tab.permission || authService.hasPermission(tab.permission)
		);
	}
	if (pageId === "module_page") {
		if (!moduleTab) return false;
		const jobType = authService.jobType;
		if (moduleTab.jobs?.length && (jobType === "civilian" || !moduleTab.jobs.includes(jobType))) return false;
		if (!moduleTab.permissions?.length) return true;
		return authService.hasAnyPermission(...moduleTab.permissions);
	}
	if (authService.jobType === "doj" && DOJ_SHARED_PAGES.includes(pageId)) return true;
	const requiredPerms = PAGE_PERMISSIONS[pageId];
	if (!requiredPerms) return true;
	return authService.hasAnyPermission(...requiredPerms);
}
