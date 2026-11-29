local resourceName = tostring(GetCurrentResourceName())

local function getDepartment(source, permission)
    if not CheckAuth(source) or not CheckPermission(source, permission) then return nil end
    local _, policeJobType = GetPoliceJobs()
    if ps.getJobType(source) ~= policeJobType then return nil end
    return ps.getJobName(source)
end

local function isLEODepartment(name)
    if type(name) ~= 'string' or #name > 64 then return false end
    local job = (ps.getJobTable() or {})[name]
    local _, policeJobType = GetPoliceJobs()
    return job and job.type == policeJobType
end

ps.registerCallback(resourceName .. ':server:getIADepartments', function(source)
    if not ps.getIdentifier(source) then return {} end

    local departments = {}
    local _, policeJobType = GetPoliceJobs()
    for name, job in pairs(ps.getJobTable() or {}) do
        if job.type == policeJobType and #name <= 64 then
            departments[#departments + 1] = { name = name, label = job.label or name }
        end
    end
    table.sort(departments, function(a, b) return a.label < b.label end)
    return departments
end)

local function buildComplaintNumber(id)
    local year = os.date('%Y')
    return ('IA-%s-%05d'):format(year, id)
end

-- Submit a complaint (NO CheckAuth -- civilians can submit)
ps.registerCallback(resourceName .. ':server:submitComplaint', function(source, data)
    local src = source
    if type(data) ~= 'table' or not isLEODepartment(data.department) then
        return { success = false, error = 'Select a law enforcement department' }
    end

    local phone = data.complainantPhone or data.complainant_phone
    phone = type(phone) == 'string' and phone:match('^%s*(.-)%s*$') or ''
    if #phone > 20 or not phone:find('%d') or not phone:match('^%+?[%d%s().%-]+$') then
        return { success = false, error = 'Enter a valid contact phone number' }
    end

    local citizenid = ps.getIdentifier(src)
    if not citizenid then
        return { success = false, error = 'Missing citizen id' }
    end

    local player = MySQL.single.await(([[
        SELECT %s AS firstname, %s AS lastname
        FROM %s WHERE %s = ?
    ]]):format(
        TableMap.Players.rawFields.firstname, TableMap.Players.rawFields.lastname,
        TableMap.Players.table, TableMap.Players.joinKey
    ), { citizenid })

    local complainantName = 'Unknown'
    if player then
        complainantName = (player.firstname or 'Unknown') .. ' ' .. (player.lastname or '')
    end

    local witnesses = data.witnesses
    if type(witnesses) == 'table' then
        witnesses = json.encode(witnesses)
    end

    local evidence = data.evidence
    if type(evidence) == 'table' then
        evidence = json.encode(evidence)
    end

    local officerName = data.officerName or data.officer_name or ''
    local officerBadge = data.officerBadge or data.officer_badge or ''
    local incidentDate = data.incidentDate or data.incident_date or ''
    local incidentLocation = data.incidentLocation or data.incident_location or ''

    local complaintId = MySQL.insert.await([[
        INSERT INTO mdt_ia_complaints
        (complaint_number, complainant_citizenid, complainant_name, complainant_phone, officer_name, officer_badge,
         department, category, description, incident_date, incident_location, witnesses, evidence, status)
        VALUES (LEFT(REPLACE(UUID(), '-', ''), 20), ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'open')
    ]], {
        citizenid,
        complainantName,
        phone,
        officerName,
        officerBadge,
        data.department,
        data.category or 'other',
        data.description or '',
        incidentDate,
        incidentLocation,
        witnesses or '[]',
        evidence or '[]'
    })

    if not complaintId then
        return { success = false, error = 'Failed to submit complaint' }
    end

    local complaintNumber = buildComplaintNumber(complaintId)
    MySQL.update.await('UPDATE mdt_ia_complaints SET complaint_number = ? WHERE id = ?', { complaintNumber, complaintId })

    return {
        success = true,
        complaintNumber = complaintNumber
    }
end)

-- Get paginated list of IA complaints
ps.registerCallback(resourceName .. ':server:getIAComplaints', function(source, pageNum, filters)
    local src = source
    local department = getDepartment(src, 'ia_view')
    if not department then return { complaints = {}, hasMore = false } end

    filters = type(filters) == 'table' and filters or {}
    local page = math.max(1, math.floor(tonumber(pageNum) or 1))
    local limit = Config.Pagination and Config.Pagination.Cases or 20
    local offset = (page - 1) * limit

    local clauses = { 'department = ?' }
    local values = { department }

    if type(filters.status) == 'string' and filters.status ~= '' then
        clauses[#clauses + 1] = 'status = ?'
        values[#values + 1] = filters.status
    end

    if type(filters.search) == 'string' and filters.search ~= '' then
        clauses[#clauses + 1] = '(officer_name LIKE ? OR complainant_name LIKE ? OR complaint_number LIKE ?)'
        local searchTerm = '%' .. filters.search .. '%'
        values[#values + 1] = searchTerm
        values[#values + 1] = searchTerm
        values[#values + 1] = searchTerm
    end

    local whereClause = 'WHERE ' .. table.concat(clauses, ' AND ')

    values[#values + 1] = limit + 1
    values[#values + 1] = offset

    local query = ([[
        SELECT id, complaint_number, complainant_name, officer_name, officer_badge, officer_citizenid, department,
               category, status, assigned_to_name, created_at
        FROM mdt_ia_complaints
        %s
        ORDER BY created_at DESC, id DESC
        LIMIT ? OFFSET ?
    ]]):format(whereClause)

    local ok, rows = pcall(MySQL.query.await, query, values)

    if not ok then
        print('^1[ps-mdt] getIAComplaints QUERY FAILED: ' .. tostring(rows) .. '^0')
        return { complaints = {}, hasMore = false }
    end

    rows = rows or {}
    local hasMore = #rows > limit
    if hasMore then rows[#rows] = nil end
    return { complaints = rows, hasMore = hasMore }
end)

-- Get single IA complaint with notes
ps.registerCallback(resourceName .. ':server:getIAComplaint', function(source, data)
    local src = source
    local department = getDepartment(src, 'ia_view')
    if not department then return { success = false, error = 'Unauthorized' } end

    local complaintId = tonumber(data)
    if not complaintId then
        return { success = false, error = 'Invalid complaint id' }
    end

    local complaint = MySQL.single.await('SELECT * FROM mdt_ia_complaints WHERE id = ? AND department = ?', { complaintId, department })
    if not complaint then
        return { success = false, error = 'Complaint not found' }
    end

    local nOk, notes = pcall(MySQL.query.await, [[
        SELECT id, complaint_id, content, author_citizenid, author_name, created_at
        FROM mdt_ia_notes
        WHERE complaint_id = ? AND EXISTS (
            SELECT 1 FROM mdt_ia_complaints WHERE id = ? AND department = ?
        )
        ORDER BY created_at DESC
    ]], { complaintId, complaintId, department })

    return {
        success = true,
        data = {
            complaint = complaint,
            notes = (nOk and notes) or {}
        }
    }
end)

-- Get department complaint history for a linked officer
ps.registerCallback(resourceName .. ':server:getIAHistoryForOfficer', function(source, officerCitizenId)
    local src = source
    local department = getDepartment(src, 'ia_view')
    if not department then return {} end
    if type(officerCitizenId) ~= 'string' or not officerCitizenId:find('%S') then return {} end

    local ok, rows = pcall(MySQL.query.await, [[
        SELECT id, complaint_number, category, status, created_at
        FROM mdt_ia_complaints
        WHERE department = ? AND officer_citizenid = ?
        ORDER BY created_at DESC, id DESC
        LIMIT 50
    ]], { department, officerCitizenId })

    if not ok then return {} end
    return rows or {}
end)

-- Update IA complaint details (officer, badge, date, location)
ps.registerCallback(resourceName .. ':server:updateIAComplaintInfo', function(source, complaintId, updates)
    local src = source
    local department = getDepartment(src, 'ia_manage')
    if not department then return { success = false, error = 'Unauthorized' } end

    complaintId = tonumber(complaintId)
    if not complaintId or type(updates) ~= 'table' then
        return { success = false, error = 'Invalid complaint id' }
    end

    local sets = {}
    local vals = {}

    local destination = updates.department
    local transferred = destination ~= nil and destination ~= department
    if transferred then
        if updates.confirmDepartment ~= destination or not isLEODepartment(destination) then
            return { success = false, error = 'Confirm a valid destination department' }
        end
        sets[#sets + 1] = 'department = ?'
        vals[#vals + 1] = destination
    end

    local officerCitizenId = updates.officer_citizenid
    if officerCitizenId ~= nil then
        if type(officerCitizenId) ~= 'string' or #officerCitizenId > 50 or not officerCitizenId:find('%S') then
            return { success = false, error = 'Invalid officer citizen ID' }
        end

        local _, policeJobType = GetPoliceJobs()
        local officer = MySQL.single.await([[
            SELECT e.citizen_id, e.citizen_name, e.metadata
            FROM bs_employees e
            INNER JOIN bs_businesses b ON b.id = e.business_id
            WHERE e.citizen_id = ? AND b.type = ?
            ORDER BY b.id
            LIMIT 1
        ]], { officerCitizenId, policeJobType })
        if not officer then
            return { success = false, error = 'Officer could not be verified on the law enforcement roster' }
        end

        local metadata = officer.metadata
        if type(metadata) == 'string' then
            local ok, decoded = pcall(json.decode, metadata)
            metadata = ok and decoded or nil
        end
        if type(metadata) ~= 'table' then metadata = {} end
        sets[#sets + 1] = 'officer_citizenid = ?'
        vals[#vals + 1] = officer.citizen_id
        sets[#sets + 1] = 'officer_name = ?'
        vals[#vals + 1] = officer.citizen_name
        sets[#sets + 1] = 'officer_badge = ?'
        vals[#vals + 1] = tostring(metadata.badge_number or metadata.callsign or '')
    else
        if type(updates.officer_name) == 'string' then
            sets[#sets + 1] = 'officer_name = IF(officer_citizenid IS NULL, ?, officer_name)'
            vals[#vals + 1] = updates.officer_name
        end
        if type(updates.officer_badge) == 'string' then
            sets[#sets + 1] = 'officer_badge = IF(officer_citizenid IS NULL, ?, officer_badge)'
            vals[#vals + 1] = updates.officer_badge
        end
    end
    if type(updates.incident_date) == 'string' then
        sets[#sets + 1] = 'incident_date = ?'
        vals[#vals + 1] = updates.incident_date
    end
    if type(updates.incident_location) == 'string' then
        sets[#sets + 1] = 'incident_location = ?'
        vals[#vals + 1] = updates.incident_location
    end

    if #sets == 0 then
        return { success = false, error = 'No fields to update' }
    end

    vals[#vals + 1] = complaintId
    vals[#vals + 1] = department
    local changed = MySQL.update.await(
        'UPDATE mdt_ia_complaints SET ' .. table.concat(sets, ', ') .. ' WHERE id = ? AND department = ?', vals)
    if changed == 0 then
        local exists = MySQL.scalar.await(
            'SELECT 1 FROM mdt_ia_complaints WHERE id = ? AND department = ?', { complaintId, department })
        if not exists then
            return { success = false, error = 'Complaint unavailable in your department' }
        end
    end
    return { success = true, transferred = transferred }
end)

-- Update IA complaint status
ps.registerCallback(resourceName .. ':server:updateIAStatus', function(source, complaintId, status)
    local src = source
    local department = getDepartment(src, 'ia_manage')
    if not department then return { success = false, error = 'Unauthorized' } end

    complaintId = tonumber(complaintId)
    if not complaintId or not status then
        return { success = false, error = 'Invalid complaint id or status' }
    end

    local ok, err = pcall(MySQL.update.await, 'UPDATE mdt_ia_complaints SET status = ? WHERE id = ? AND department = ?', { status, complaintId, department })
    if not ok then
        ps.warn('[updateIAStatus] Failed: ' .. tostring(err))
        return { success = false, error = 'Failed to update status: ' .. tostring(err) }
    end

    return { success = true }
end)

-- Assign an investigator to an IA complaint (or unassign with '__unassign__')
ps.registerCallback(resourceName .. ':server:assignIAComplaint', function(source, complaintId, assigneeCitizenId)
    local src = source
    local department = getDepartment(src, 'ia_manage')
    if not department then return { success = false, error = 'Unauthorized' } end

    complaintId = tonumber(complaintId)
    if not complaintId or not assigneeCitizenId then
        return { success = false, error = 'Invalid complaint or assignee' }
    end

    -- Handle unassign
    if assigneeCitizenId == '__unassign__' then
        MySQL.update.await('UPDATE mdt_ia_complaints SET assigned_to = NULL, assigned_to_name = NULL WHERE id = ? AND department = ?', { complaintId, department })
        return { success = true }
    end

    local profile = MySQL.single.await('SELECT fullname FROM mdt_profiles WHERE citizenid = ?', { assigneeCitizenId })
    local assigneeName = profile and profile.fullname or 'Unknown'

    MySQL.update.await('UPDATE mdt_ia_complaints SET assigned_to = ?, assigned_to_name = ? WHERE id = ? AND department = ?', {
        assigneeCitizenId,
        assigneeName,
        complaintId,
        department
    })

    return { success = true }
end)

-- Add a note to an IA complaint
ps.registerCallback(resourceName .. ':server:addIANote', function(source, complaintId, content)
    local src = source
    local department = getDepartment(src, 'ia_manage')
    if not department then return { success = false, error = 'Unauthorized' } end

    complaintId = tonumber(complaintId)
    if not complaintId or not content or content == '' then
        return { success = false, error = 'Invalid complaint or empty note' }
    end

    local citizenId = ps.getIdentifier(src)
    local profile = MySQL.single.await('SELECT fullname FROM mdt_profiles WHERE citizenid = ?', { citizenId })
    local authorName = profile and profile.fullname or 'Unknown'

    MySQL.insert.await([[
        INSERT INTO mdt_ia_notes (complaint_id, content, author_citizenid, author_name)
        SELECT id, ?, ?, ? FROM mdt_ia_complaints WHERE id = ? AND department = ?
    ]], { content, citizenId, authorName, complaintId, department })

    return { success = true }
end)

-- Delete a note from an IA complaint
ps.registerCallback(resourceName .. ':server:deleteIANote', function(source, noteId, complaintId)
    local src = source
    local department = getDepartment(src, 'ia_manage')
    if not department then return { success = false, error = 'Unauthorized' } end

    noteId = tonumber(noteId)
    complaintId = tonumber(complaintId)
    if not noteId or not complaintId then
        return { success = false, error = 'Invalid note or complaint' }
    end

    MySQL.query.await('DELETE FROM mdt_ia_notes WHERE id = ? AND complaint_id IN (SELECT id FROM mdt_ia_complaints WHERE id = ? AND department = ?)', { noteId, complaintId, department })
    return { success = true }
end)
