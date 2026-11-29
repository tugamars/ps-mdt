local OfficerAwardData = require 'server.officer_awards'

local function getRadioChannel(playerSource)
    if not playerSource then return 0 end
    local channel = 0
    pcall(function()
        channel = Player(playerSource).state.radioChannel or 0
    end)
    return tonumber(channel) or 0
end

local function getCertifications(citizenid)
    EnsureProfileExists(citizenid)

    local profile = MySQL.single.await('SELECT certifications FROM mdt_profiles WHERE citizenid = ?', { citizenid })
    if not profile then
        return {}
    end

    if profile.certifications and profile.certifications ~= '' then
        local ok, decoded = pcall(json.decode, profile.certifications)
        if ok and type(decoded) == 'table' then
            return decoded
        end
    end

    return {}
end

local function decodeCertifications(value)
    if not value or value == '' then return {} end
    local ok, decoded = pcall(json.decode, value)
    return ok and type(decoded) == 'table' and decoded or {}
end

ps.registerCallback('ps-mdt:server:getOfficerProfile', function(source, payload)
    local src = source
    if not CheckAuth(src) then return { success = false, message = 'Unauthorized' } end
    local citizenid = payload and payload.citizenid
    if not citizenid or citizenid == '' then return { success = false, message = 'Missing officer ID' } end

    EnsureProfileExists(citizenid)
    local profile = MySQL.single.await([[SELECT profilepicture, certifications, officer_phone, officer_email
        FROM mdt_profiles WHERE citizenid = ?]], { citizenid })
    if not profile then return { success = false, message = 'Officer not found' } end

    local reports = MySQL.query.await([[SELECT id, title, type, datecreated
        FROM mdt_reports WHERE author = ? ORDER BY datecreated DESC LIMIT 10]], { citizenid }) or {}
    local cases = MySQL.query.await([[SELECT DISTINCT mc.id, mc.case_number, mc.title, mc.status, mc.updated_at
        FROM mdt_cases mc LEFT JOIN mdt_case_officers mco ON mco.case_id = mc.id
        WHERE mco.citizenid = ? OR mc.created_by = ? ORDER BY mc.updated_at DESC LIMIT 10]], { citizenid, citizenid }) or {}
    local reportStats = MySQL.single.await([[SELECT COUNT(*) AS reports_all_time,
        COALESCE(SUM(CASE WHEN datecreated >= DATE_SUB(NOW(), INTERVAL 30 DAY) THEN 1 ELSE 0 END), 0) AS reports_last_30,
        COALESCE(SUM(CASE WHEN type = 'Arrest Report' THEN 1 ELSE 0 END), 0) AS arrests_all_time,
        COALESCE(SUM(CASE WHEN type = 'Arrest Report' AND datecreated >= DATE_SUB(NOW(), INTERVAL 30 DAY) THEN 1 ELSE 0 END), 0) AS arrests_last_30,
        COALESCE(SUM(CASE WHEN type = 'Citation' THEN 1 ELSE 0 END), 0) AS citations_all_time,
        COALESCE(SUM(CASE WHEN type = 'Citation' AND datecreated >= DATE_SUB(NOW(), INTERVAL 30 DAY) THEN 1 ELSE 0 END), 0) AS citations_last_30
        FROM mdt_reports WHERE author = ?]], { citizenid }) or {}
    local chargeStats = MySQL.single.await([[SELECT COALESCE(SUM(rc.fine), 0) AS fines_all_time,
        COALESCE(SUM(CASE WHEN r.datecreated >= DATE_SUB(NOW(), INTERVAL 30 DAY) THEN rc.fine ELSE 0 END), 0) AS fines_last_30,
        COALESCE(SUM(rc.time), 0) AS jail_time_all_time,
        COALESCE(SUM(CASE WHEN r.datecreated >= DATE_SUB(NOW(), INTERVAL 30 DAY) THEN rc.time ELSE 0 END), 0) AS jail_time_last_30 FROM mdt_reports_charges rc
        INNER JOIN mdt_reports r ON r.id = rc.reportid WHERE r.author = ?]], { citizenid }) or {}

    local requesterCitizenId = tostring(ps.getIdentifier(src) or ''):lower()
    local requestedCitizenId = tostring(citizenid):lower()

    return { success = true, data = {
        picture = profile.profilepicture or '', phone = profile.officer_phone or '', email = profile.officer_email or '',
        canEdit = requesterCitizenId ~= '' and requesterCitizenId == requestedCitizenId,
        certifications = decodeCertifications(profile.certifications), reports = reports, cases = cases,
        awards = OfficerAwardData.getAwards(citizenid, true),
        stats = {
            last30Days = { reports = tonumber(reportStats.reports_last_30) or 0, arrests = tonumber(reportStats.arrests_last_30) or 0,
                citations = tonumber(reportStats.citations_last_30) or 0, fines = tonumber(chargeStats.fines_last_30) or 0,
                jailTime = tonumber(chargeStats.jail_time_last_30) or 0 },
            allTime = { reports = tonumber(reportStats.reports_all_time) or 0, arrests = tonumber(reportStats.arrests_all_time) or 0,
                citations = tonumber(reportStats.citations_all_time) or 0, fines = tonumber(chargeStats.fines_all_time) or 0,
                jailTime = tonumber(chargeStats.jail_time_all_time) or 0 }
        }
    } }
end)

ps.registerCallback('ps-mdt:server:updateMyOfficerProfile', function(source, payload)
    local src = source
    if not CheckAuth(src) then return { success = false, message = 'Unauthorized' } end
    local citizenid = ps.getIdentifier(src)
    if not citizenid then return { success = false, message = 'Missing officer ID' } end
    payload = payload or {}
    local phone = tostring(payload.phone or ''):sub(1, 50)
    local email = tostring(payload.email or ''):sub(1, 120)
    local picture = tostring(payload.picture or ''):sub(1, 500)
    if email ~= '' and not email:match('^[^%s@]+@[^%s@]+%.[^%s@]+$') then return { success = false, message = 'Enter a valid email address' } end
    if picture ~= '' and not picture:match('^https?://') then return { success = false, message = 'Profile photo must use an http(s) URL' } end
    EnsureProfileExists(citizenid)
    MySQL.update.await('UPDATE mdt_profiles SET officer_phone = ?, officer_email = ?, profilepicture = ? WHERE citizenid = ?', { phone, email, picture, citizenid })
    return { success = true, message = 'Profile updated' }
end)

local function buildRosterFromQbx()
    local rosterList = {}
    local activeUnits = {}
    local members = {}
    local policeJobs = (Config and Config.PoliceJobs) or { 'police' }
    local qbx = exports['qbx_core']

    for _, jobName in ipairs(policeJobs) do
        local groupMembers = qbx:GetGroupMembers(jobName, 'job') or {}
        for _, member in ipairs(groupMembers) do
            if member.citizenid then
                members[member.citizenid] = true
            end
        end
    end

    for _, player in ipairs(qbx:GetQBPlayers() or {}) do
        local data = player.PlayerData or nil
        if data and data.job then
            local job = data.job
            if IsPoliceJob(job.name, job.type) then
                members[data.citizenid] = true
            end
        end
    end

    for _, row in ipairs(MySQL.query.await(
        ('SELECT %s AS citizenid, %s AS job_raw FROM %s'):format(
            TableMap.Players.rawFields.citizenid, TableMap.Players.rawFields.job,
            TableMap.Players.table
        ), {}) or {}) do
        local job = row.job_raw and json.decode(row.job_raw) or { name = row.job_raw }
        if IsPoliceJob(job.name, job.type) then
            members[row.citizenid] = true
        end
    end

    for citizenid, _ in pairs(members) do
        local onlinePlayer = qbx:GetPlayerByCitizenId(citizenid)
        local player = onlinePlayer or qbx:GetOfflinePlayer(citizenid)
        if player and player.PlayerData then
            local data = player.PlayerData
            local job = data.job or {}
            local callsign = data.metadata and data.metadata.callsign or 'N/A'
            local fullname = data.charinfo and (data.charinfo.firstname .. ' ' .. data.charinfo.lastname) or 'Unknown'
            local rank = job.grade and job.grade.name or 'Officer'
            local department = job.name or 'police'
            local certifications = getCertifications(citizenid)

            local onlineSrc = onlinePlayer and (onlinePlayer.PlayerData and onlinePlayer.PlayerData.source or onlinePlayer.source) or nil
            rosterList[#rosterList + 1] = {
                id = #rosterList + 1,
                citizenid = citizenid,
                callsign = callsign,
                firstName = data.charinfo and data.charinfo.firstname or 'N/A',
                lastName = data.charinfo and data.charinfo.lastname or 'N/A',
                rank = rank,
                department = department,
                status = (onlinePlayer and job.onduty) and 'On Duty' or 'Off Duty',
                certifications = certifications,
                badgeNumber = callsign,
                radioChannel = getRadioChannel(onlineSrc)
            }

            if rosterList[#rosterList].status == 'On Duty' then
                activeUnits[#activeUnits + 1] = {
                    id = rosterList[#rosterList].id,
                    badgeNumber = rosterList[#rosterList].badgeNumber,
                    callsign = rosterList[#rosterList].callsign,
                    firstName = rosterList[#rosterList].firstName,
                    lastName = rosterList[#rosterList].lastName,
                }
            end
        end
    end

    return {
        roster = rosterList,
        activeUnits = activeUnits
    }
end

local function checkDuty(citizenid)
    local player = ps.getPlayerByIdentifier(citizenid)

    if not player then return 'Off Duty' end

    local src = player.source or (player.PlayerData and player.PlayerData.source)
    if not src then return 'Off Duty' end

    if IsPoliceJob(ps.getJobName(src), ps.getJobType(src)) and ps.getJobDuty(src) then
        return 'On Duty'
    end
    return 'Off Duty'
end

ps.registerCallback('ps-mdt:server:getRosterList', function(source)
    --[[
    if GetResourceState('qbx_core') == 'started' and exports['qbx_core'] then
        return buildRosterFromQbx()
    end

    local rosterList = {}
    local activeUnits = {}
    local policeJobs = (Config and Config.PoliceJobs) or { 'police' }
    local jobLookup = {}
    for _, jobName in ipairs(policeJobs) do
        jobLookup[tostring(jobName)] = true
    end
    local jobType = Config and Config.PoliceJobType and tostring(Config.PoliceJobType) or nil

    local employees = {}
    if GetResourceState('ps-multijob') == 'started' and exports['ps-multijob'] then
        for _, jobName in ipairs(policeJobs) do
            local list = exports['ps-multijob']:getEmployees(jobName) or {}
            for _, employee in pairs(list) do
                if employee and employee.citizenid then
                    employees[employee.citizenid] = employee
                end
            end
        end
    end
    --]]

    local jobType = ps.getJobData(source, "type") or "other";

    local jobsTable = ps.getJobTable();

    local rosterPrelim={};

    for k,v in pairs(jobsTable) do
        if(v.type == jobType) then
            local employees = ps.getJobEmployees(k);

            for j, l in ipairs(employees) do
                rosterPrelim[#rosterPrelim+1] = l;
            end
        end
    end

    local rosterList = {};
    local activeUnits = {};

    for k,v in ipairs(rosterPrelim) do
        local citizenid = v.citizenid;
        local callsign = v.callsign or 'N/A';
        local firstName = v.firstName or 'N/A';
        local lastName = v.lastName or 'N/A';
        local rank = v.rank or 'Officer';
        local department = v.department or 'police';
        local status = checkDuty(citizenid);
        local onlinePlayer = ps.getPlayerByIdentifier(citizenid);
        local onlineSrc = onlinePlayer and (onlinePlayer.source or (onlinePlayer.PlayerData and onlinePlayer.PlayerData.source)) or nil;

        rosterList[#rosterList + 1] = {
            id = #rosterList + 1,
            citizenid = citizenid,
            callsign = callsign,
            firstName = firstName,
            lastName = lastName,
            rank = rank,
            department = department,
            status = status,
            certifications = getCertifications(citizenid),
            badgeNumber = callsign,
            radioChannel = getRadioChannel(onlineSrc)
        }

        if status == 'On Duty' then
            activeUnits[#activeUnits + 1] = {
                id = rosterList[#rosterList].id,
                badgeNumber = rosterList[#rosterList].badgeNumber,
                callsign = rosterList[#rosterList].callsign,
                firstName = rosterList[#rosterList].firstName,
                lastName = rosterList[#rosterList].lastName,
            }
        end
    end

    --[[
    local _P = TableMap.Players
    for _, citizen in pairs(MySQL.query.await(
        ('SELECT %s AS citizenid, %s AS firstname, %s AS lastname, %s AS jobname, %s AS jobtype, %s AS job_raw, %s AS metadata FROM %s'):format(
            _P.rawFields.citizenid,
            _P.rawFields.firstname, _P.rawFields.lastname,
            _P.rawFields.job,   -- jobname (plain string for NDCore, or JSON col for QBCore)
            _P.rawFields.job,   -- jobtype (same source; decoded below)
            _P.rawFields.job,   -- job_raw for full JSON decode on QBCore
            _P.rawFields.metadata,
            _P.table
        ), {}) or {}) do
        local citizenid = citizen.citizenid
        -- For QBCore the job_raw column is JSON; for NDCore it's a plain string job name
        local job = {}
        if citizen.job_raw then
            local ok, decoded = pcall(json.decode, citizen.job_raw)
            if ok and type(decoded) == 'table' then
                job = decoded
            else
                -- NDCore: job_raw is a plain string (job name)
                job = { name = citizen.job_raw, type = nil }
            end
        end
        local metadata = citizen.metadata and json.decode(citizen.metadata) or {}
        local jobName = job.name or citizen.jobname or nil
        if type(jobName) == 'string' then jobName = tostring(jobName) end
        local jobType = job.type or nil
        local isPolice = (jobName and jobLookup[jobName]) or (jobType and jobType and tostring(jobType) == jobType)
        if isPolice then
            local employee = employees[citizenid] or {}
            local callsign = metadata.callsign or 'N/A'
            -- firstname/lastname resolved directly from mapping (no charinfo decode needed)
            local firstName = citizen.firstname or 'N/A'
            local lastName = citizen.lastname or 'N/A'
            local rank = job.grade and job.grade.name or employee.grade and ps.getSharedJobGradeData(jobName or 'police', employee.grade, 'name') or 'Officer'
            local status = checkDuty(citizenid)
            local onlinePlayer = ps.getPlayerByIdentifier(citizenid)
            local onlineSrc = onlinePlayer and (onlinePlayer.source or (onlinePlayer.PlayerData and onlinePlayer.PlayerData.source)) or nil
            rosterList[#rosterList + 1] = {
                id = #rosterList + 1,
                citizenid = citizenid,
                callsign = callsign,
                firstName = firstName,
                lastName = lastName,
                rank = rank,
                department = jobName or employee.job or 'police',
                status = status,
                certifications = getCertifications(citizenid),
                badgeNumber = callsign,
                radioChannel = getRadioChannel(onlineSrc)
            }
            if status == 'On Duty' then
                activeUnits[#activeUnits + 1] = {
                    id = rosterList[#rosterList].id,
                    badgeNumber = rosterList[#rosterList].badgeNumber,
                    callsign = rosterList[#rosterList].callsign,
                    firstName = rosterList[#rosterList].firstName,
                    lastName = rosterList[#rosterList].lastName,
                }
            end
        end
    end
    --]]
    return {
        roster = rosterList,
        activeUnits = activeUnits
    }
end)

-- Get available officer tags/certifications (filtered by job type)
ps.registerCallback('ps-mdt:server:getOfficerTags', function(source)
    local src = source
    if not CheckAuth(src) then return {} end

    local jobType = ps.getJobType(src)
    local rows
    if jobType and (jobType == 'leo' or jobType == 'ems') then
        rows = MySQL.query.await([[
            SELECT id, name, color FROM mdt_tags
            WHERE type IN ('officer', 'both')
              AND (job_type = ? OR job_type = 'all' OR job_type IS NULL)
            ORDER BY name ASC
        ]], { jobType })
    else
        rows = MySQL.query.await([[
            SELECT id, name, color FROM mdt_tags
            WHERE type IN ('officer', 'both')
            ORDER BY name ASC
        ]])
    end
    return rows or {}
end)

-- Update officer certifications
ps.registerCallback('ps-mdt:server:updateOfficerCertifications', function(source, payload)
    local src = source
    if not CheckAuth(src) then return { success = false, message = 'Unauthorized' } end
    if not CheckPermission(src, 'roster_manage_certifications') then
        return { success = false, message = 'No permission to manage certifications' }
    end

    payload = payload or {}
    local citizenid = payload.citizenid
    local certifications = payload.certifications

    if not citizenid or type(certifications) ~= 'table' then
        return { success = false, message = 'Invalid payload' }
    end

    EnsureProfileExists(citizenid)

    local encoded = json.encode(certifications)
    MySQL.update.await('UPDATE mdt_profiles SET certifications = ? WHERE citizenid = ?', { encoded, citizenid })

    return { success = true }
end)

-- Get job grades for a specific department
ps.registerCallback('ps-mdt:server:getJobGrades', function(source, payload)
    local src = source
    if Config.RosterManagement.rank == false then
        return {}
    end
    if not CheckAuth(src) then return {} end
    if not CheckPermission(src, 'roster_manage_officers') then return {} end

    payload = payload or {}
    local jobName = payload.job or 'police'

    local jobData = ps.getSharedJob(jobName)
    if not jobData or not jobData.grades then return {} end

    local grades = {}
    for gradeKey, gradeValue in pairs(jobData.grades) do
        grades[#grades + 1] = {
            grade = tonumber(gradeKey) or 0,
            name = gradeValue.name or ('Grade ' .. gradeKey),
            isBoss = gradeValue.isboss == true or gradeValue.isBoss == true or gradeValue.boss == true,
        }
    end

    table.sort(grades, function(a, b) return a.grade < b.grade end)
    return grades
end)

-- Promote/demote an officer (change their job grade)
ps.registerCallback('ps-mdt:server:promoteOfficer', function(source, payload)
    local src = source
    if Config.RosterManagement.rank == false then
        return { success = false, message = 'Rank management is disabled' }
    end
    if not CheckAuth(src) then return { success = false, message = 'Unauthorized' } end
    if not CheckPermission(src, 'roster_manage_officers') then
        return { success = false, message = 'No permission to manage officers' }
    end

    payload = payload or {}
    local citizenid = payload.citizenid
    local jobName = payload.job
    local newGrade = tonumber(payload.grade)

    if not citizenid or not jobName or not newGrade then
        return { success = false, message = 'Missing required fields' }
    end

    -- Validate the grade exists
    local gradeData = ps.getSharedJobGrade(jobName, newGrade)
    if not gradeData then
        return { success = false, message = 'Invalid grade for this job' }
    end

    -- Find the target player (must be online for QBCore SetJob)
    local targetPlayer = ps.getPlayerByIdentifier(citizenid)
    if not targetPlayer then
        return { success = false, message = 'Officer must be online to change rank' }
    end

    local targetSrc = targetPlayer.source or (targetPlayer.PlayerData and targetPlayer.PlayerData.source)
    if not targetSrc then
        return { success = false, message = 'Could not resolve officer source' }
    end

    -- Don't allow changing your own rank
    if targetSrc == src then
        return { success = false, message = 'You cannot change your own rank' }
    end

    ps.setJob(targetSrc, jobName, newGrade)

    local gradeName = gradeData.name or ('Grade ' .. newGrade)

    if ps.auditLog then
        ps.auditLog(src, 'officer_promoted', 'officers', citizenid, {
            job = jobName,
            grade = newGrade,
            gradeName = gradeName,
        })
    end

    return { success = true, message = 'Officer rank updated to ' .. gradeName }
end)

-- Fire an officer (set their job to unemployed)
ps.registerCallback('ps-mdt:server:fireOfficer', function(source, payload)
    local src = source
    if Config.RosterManagement.rank == false then
        return { success = false, message = 'Rank management is disabled' }
    end
    if not CheckAuth(src) then return { success = false, message = 'Unauthorized' } end
    if not CheckPermission(src, 'roster_manage_officers') then
        return { success = false, message = 'No permission to manage officers' }
    end

    payload = payload or {}
    local citizenid = payload.citizenid

    if not citizenid then
        return { success = false, message = 'Missing citizen ID' }
    end

    local targetPlayer = ps.getPlayerByIdentifier(citizenid)
    if not targetPlayer then
        return { success = false, message = 'Officer must be online to be terminated' }
    end

    local targetSrc = targetPlayer.source or (targetPlayer.PlayerData and targetPlayer.PlayerData.source)
    if not targetSrc then
        return { success = false, message = 'Could not resolve officer source' }
    end

    -- Don't allow firing yourself
    if targetSrc == src then
        return { success = false, message = 'You cannot fire yourself' }
    end

    ps.setJob(targetSrc, 'unemployed', 0)

    if ps.auditLog then
        ps.auditLog(src, 'officer_fired', 'officers', citizenid, {})
    end

    return { success = true, message = 'Officer has been terminated' }
end)

-- Update officer callsign (wrapper around existing setCallsign for NUI)
ps.registerCallback('ps-mdt:server:updateOfficerCallsign', function(source, payload)
    local src = source
    if Config.RosterManagement.callsign == false then
        return { success = false, message = 'Callsign management is disabled' }
    end
    if not CheckAuth(src) then return { success = false, message = 'Unauthorized' } end
    if not CheckPermission(src, 'roster_manage_officers') then
        return { success = false, message = 'No permission to manage officers' }
    end

    payload = payload or {}
    local citizenid = payload.citizenid
    local newCallsign = payload.callsign

    if not citizenid or not newCallsign or newCallsign == '' then
        return { success = false, message = 'Missing citizen ID or callsign' }
    end

    -- Use the existing setCallsign callback logic
    local ok, QBCore = pcall(function() return exports['qb-core']:GetCoreObject() end)
    if not ok or not QBCore then
        return { success = false, message = 'Core framework not available' }
    end

    local Player = QBCore.Functions.GetPlayerByCitizenId(citizenid)
    if not Player then
        return { success = false, message = 'Officer must be online to update callsign' }
    end

    Player.Functions.SetMetaData('callsign', newCallsign)

    local resourceName = GetCurrentResourceName()
    TriggerClientEvent(resourceName .. ':client:updateCallsign', Player.PlayerData.source, newCallsign)

    MySQL.update.await('UPDATE mdt_profiles SET callsign = ? WHERE citizenid = ?', { newCallsign, citizenid })

    if ps.auditLog then
        ps.auditLog(src, 'callsign_changed', 'officers', citizenid, { callsign = newCallsign })
    end

    return { success = true, message = 'Callsign updated to ' .. newCallsign }
end)

local function isRosterOfficer(source, citizenid)
    if type(citizenid) ~= 'string' or #citizenid == 0 or #citizenid > 50 then return false end
    local jobType = ps.getJobData(source, 'type') or 'other'
    for jobName, job in pairs(ps.getJobTable()) do
        if job.type == jobType then
            for _, employee in ipairs(ps.getJobEmployees(jobName) or {}) do
                if employee.citizenid == citizenid then return true end
            end
        end
    end
    return false
end

ps.registerCallback('ps-mdt:server:getOfficerAwards', function(source, payload)
    if not CheckAuth(source) or not CheckPermission(source, 'roster_manage_officers') then
        return { success = false, message = 'No permission to manage officers' }
    end
    if type(payload) ~= 'table' or not isRosterOfficer(source, payload.citizenid) then
        return { success = false, message = 'Officer is unavailable on your roster' }
    end

    local awards = MySQL.query.await([[
        SELECT a.id, a.name, a.icon, a.image_url AS imageUrl, oa.award_id AS assigned_id
        FROM mdt_awards a
        LEFT JOIN mdt_officer_awards oa ON oa.award_id = a.id AND oa.citizenid = ?
        WHERE a.goal_type = 'manual'
        ORDER BY a.display_order, a.id
    ]], { payload.citizenid })
    if not awards then return { success = false, message = 'Failed to load awards' } end
    for _, award in ipairs(awards) do
        award.assigned = award.assigned_id ~= nil
        award.assigned_id = nil
    end
    return { success = true, awards = awards }
end)

ps.registerCallback('ps-mdt:server:setOfficerAward', function(source, payload)
    if not CheckAuth(source) or not CheckPermission(source, 'roster_manage_officers') then
        return { success = false, message = 'No permission to manage officers' }
    end
    if type(payload) ~= 'table' or type(payload.assigned) ~= 'boolean' then
        return { success = false, message = 'Invalid award assignment' }
    end

    local awardId = tonumber(payload.awardId)
    if not awardId or awardId < 1 or awardId > 4294967295 or awardId % 1 ~= 0 then
        return { success = false, message = 'Invalid award ID' }
    end
    local citizenid = payload.citizenid
    if not isRosterOfficer(source, citizenid) then
        return { success = false, message = 'Officer is unavailable on your roster' }
    end

    local changed
    if payload.assigned then
        changed = MySQL.update.await([[
            INSERT IGNORE INTO mdt_officer_awards (citizenid, award_id)
            SELECT ?, id FROM mdt_awards WHERE id = ? AND goal_type = 'manual'
        ]], { citizenid, awardId })
        if changed == 0 and not MySQL.scalar.await([[
            SELECT 1 FROM mdt_awards WHERE id = ? AND goal_type = 'manual'
        ]], { awardId }) then
            return { success = false, message = 'Manual award is unavailable' }
        end
    else
        changed = MySQL.update.await([[
            DELETE FROM mdt_officer_awards WHERE citizenid = ? AND award_id = ?
        ]], { citizenid, awardId })
    end

    if changed == nil then return { success = false, message = 'Failed to update award' } end
    if changed > 0 and ps.auditLog then
        ps.auditLog(source, payload.assigned and 'award_assigned' or 'award_revoked',
            'officers', citizenid, { awardId = awardId })
    end
    return { success = true }
end)
