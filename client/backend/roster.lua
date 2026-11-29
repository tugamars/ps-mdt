RegisterNUICallback('getRoster', function(data, cb)
    if not MDTOpen then cb({}) return end
    local rosterList = ps.callback('ps-mdt:server:getRosterList')
    rosterList = rosterList or {}
    rosterList.management = Config.RosterManagement
    cb(rosterList)
end)

RegisterNUICallback('getOfficerTags', function(data, cb)
    if not MDTOpen then cb({}) return end
    local tags = ps.callback('ps-mdt:server:getOfficerTags')
    cb(tags or {})
end)

RegisterNUICallback('updateOfficerCertifications', function(data, cb)
    if not MDTOpen then cb({ success = false }) return end
    local result = ps.callback('ps-mdt:server:updateOfficerCertifications', data)
    cb(result or { success = false })
end)

RegisterNUICallback('getJobGrades', function(data, cb)
    if not MDTOpen then cb({}) return end
    local result = ps.callback('ps-mdt:server:getJobGrades', data)
    cb(result or {})
end)

RegisterNUICallback('promoteOfficer', function(data, cb)
    if not MDTOpen then cb({ success = false }) return end
    local result = ps.callback('ps-mdt:server:promoteOfficer', data)
    cb(result or { success = false })
end)

RegisterNUICallback('fireOfficer', function(data, cb)
    if not MDTOpen then cb({ success = false }) return end
    local result = ps.callback('ps-mdt:server:fireOfficer', data)
    cb(result or { success = false })
end)

RegisterNUICallback('updateOfficerCallsign', function(data, cb)
    if not MDTOpen then cb({ success = false }) return end
    local result = ps.callback('ps-mdt:server:updateOfficerCallsign', data)
    cb(result or { success = false })
end)

RegisterNUICallback('getOfficerProfile', function(data, cb)
    if not MDTOpen then cb({ success = false }) return end
    cb(ps.callback('ps-mdt:server:getOfficerProfile', data) or { success = false })
end)

RegisterNUICallback('updateMyOfficerProfile', function(data, cb)
    if not MDTOpen then cb({ success = false }) return end
    cb(ps.callback('ps-mdt:server:updateMyOfficerProfile', data) or { success = false })
end)

RegisterNUICallback('getOfficerAwards', function(data, cb)
    if not MDTOpen then cb({ success = false }) return end
    cb(ps.callback('ps-mdt:server:getOfficerAwards', data) or { success = false })
end)

RegisterNUICallback('setOfficerAward', function(data, cb)
    if not MDTOpen then cb({ success = false }) return end
    cb(ps.callback('ps-mdt:server:setOfficerAward', data) or { success = false })
end)
