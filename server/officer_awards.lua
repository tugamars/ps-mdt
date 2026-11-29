local Awards = {}

function Awards.getStats(citizenid)
    local stats = MySQL.single.await([[
        SELECT
            (SELECT COUNT(*) FROM mdt_reports WHERE author = ?) AS reports,
            (SELECT COUNT(*) FROM mdt_reports WHERE author = ? AND type = 'Arrest Report') AS arrests,
            (SELECT COUNT(DISTINCT case_id) FROM mdt_case_officers WHERE citizenid = ?) AS cases,
            (SELECT COUNT(*) FROM mdt_evidence_items WHERE created_by = ?) AS evidence,
            (SELECT COUNT(*) FROM mdt_bolos b INNER JOIN mdt_reports r ON r.id = b.reportId WHERE r.author = ?) AS bolos,
            (SELECT COUNT(*) FROM mdt_reports_warrants w INNER JOIN mdt_reports r ON r.id = w.reportid
                WHERE r.author = ?) AS warrants,
            (SELECT COALESCE(SUM(rc.fine), 0) FROM mdt_reports_charges rc
                INNER JOIN mdt_reports r ON r.id = rc.reportid WHERE r.author = ?) AS totalFined,
            (SELECT COALESCE(SUM(rc.time), 0) FROM mdt_reports_charges rc
                INNER JOIN mdt_reports r ON r.id = rc.reportid WHERE r.author = ?) AS totalMonths,
            (SELECT COUNT(*) FROM mdt_reports WHERE author = ? AND type = 'Citation') AS citations
    ]], { citizenid, citizenid, citizenid, citizenid, citizenid, citizenid, citizenid, citizenid, citizenid }) or {}
    for key, value in pairs(stats) do
        stats[key] = tonumber(value) or 0
    end
    return stats
end

local function getRows(citizenid, profileOnly)
    return MySQL.query.await([[
        SELECT a.id, a.name, a.description, a.icon, a.category, a.goal_type, a.goal_amount, a.image_url,
            DATE_FORMAT(oa.assigned_at, '%Y-%m-%d %H:%i:%s') AS assigned_at,
            DATE_FORMAT(om.earned_on, '%Y-%m-%d') AS milestone_date
        FROM mdt_awards a
        LEFT JOIN mdt_officer_awards oa ON oa.award_id = a.id AND oa.citizenid = ?
        LEFT JOIN mdt_officer_milestones om ON om.award_id = a.id AND om.citizenid = ?
        WHERE (? = 0 OR a.show_on_profile = 1)
          AND (a.goal_type <> 'manual' OR oa.award_id IS NOT NULL)
        ORDER BY a.display_order, a.id
    ]], { citizenid, citizenid, profileOnly and 1 or 0 }) or {}
end

function Awards.getAwards(citizenid, profileOnly, stats)
    local rows = getRows(citizenid, profileOnly)
    local awards, missingDates = {}, {}
    local profileOrder = {}

    for index, row in ipairs(rows) do
        local manual = row.goal_type == 'manual'
        if not manual and not stats then stats = Awards.getStats(citizenid) end
        local progress = manual and 1 or (stats[row.goal_type] or 0)
        local goalAmount = manual and 1 or (tonumber(row.goal_amount) or 1)
        local earned = progress >= goalAmount
        local receivedAt = earned and (manual and row.assigned_at or row.milestone_date) or nil

        if earned or not profileOnly then
            local award = {
                id = row.id,
                name = row.name,
                description = row.description or '',
                icon = row.icon or 'emoji_events',
                category = row.category or 'general',
                goalType = row.goal_type,
                goalAmount = goalAmount,
                progress = progress,
                earned = earned,
                imageUrl = row.image_url,
                earnedDate = receivedAt and receivedAt:sub(1, 10) or nil,
            }
            awards[#awards + 1] = award
            if profileOnly then profileOrder[row.id] = { receivedAt = receivedAt, index = index } end
            if earned and not manual and not receivedAt then missingDates[row.id] = award end
        end
    end

    local writes = {}
    for awardId, award in pairs(missingDates) do
        writes[#writes + 1] = {
            query = [[INSERT IGNORE INTO mdt_officer_milestones (citizenid, award_id, earned_on)
                SELECT ?, id, CURRENT_DATE FROM mdt_awards
                WHERE id = ? AND goal_type = ? AND goal_amount = ?]],
            values = { citizenid, awardId, award.goalType, award.goalAmount },
        }
    end
    if #writes > 0 and MySQL.transaction.await(writes) then
        for _, row in ipairs(getRows(citizenid, profileOnly)) do
            local award = missingDates[row.id]
            if award then
                award.earnedDate = row.milestone_date
                if profileOnly then profileOrder[row.id].receivedAt = row.milestone_date end
            end
        end
    end
    if profileOnly then
        table.sort(awards, function(a, b)
            local left, right = profileOrder[a.id], profileOrder[b.id]
            local leftDate, rightDate = left.receivedAt or '', right.receivedAt or ''
            if leftDate ~= rightDate then return leftDate > rightDate end
            return left.index < right.index
        end)
    end
    return awards
end

return Awards
