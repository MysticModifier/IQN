-- IQN - Intelligent Quest Navigator | MysticModifier
-- Copyright (c) 2026 MysticModifier. All rights reserved.
-- Proprietary freeware for personal use; see LICENSE.txt.
local VERSION = '0.5.0-beta-rc1'
local frame = CreateFrame('Frame')
local waypoint, lastKey, enabled
local lastReport, lastMissing, lastUnresolved
local retryPending=false
local turnedIn={}
-- Session-local completion tracking, independent of feedback consent.
local completionState, recentReady = {}, {}
local lastTitle
local mode, locked, skipped = 'Auto', nil, {}
local panel, refresh, toggleConfig, showTutorial, showFeedback
local loginPending, loginGeneration = false, 0
local legacySettings
local suspendedResume=false
local function finite(v) return type(v)=='number' and v==v and math.abs(v)<math.huge end
local function normalize(p)
    if type(p)~='table' then p={} end
    local enums={menuStyle={Radial=true,Classic=true,Compact=true},theme={Slate=true,Parchment=true,Forest=true,Midnight=true},zoneMode={Unrestricted=true,Current=true,Selected=true,Only=true},notificationMode={standard=true,silent=true,verbose=true},mode={Auto=true,Forward=true,N=true,NE=true,E=true,SE=true,S=true,SW=true,W=true,NW=true},point={CENTER=true,TOP=true,BOTTOM=true,LEFT=true,RIGHT=true,TOPLEFT=true,TOPRIGHT=true,BOTTOMLEFT=true,BOTTOMRIGHT=true}}
    for k,allowed in pairs(enums) do if type(p[k])~='string' or not allowed[p[k]] then p[k]=nil end end
    for _,k in ipairs({'active','resumeLogin','hideCombat','hidden','tutorialSeen','initialized'}) do if type(p[k])~='boolean' then p[k]=nil end end
    for _,k in ipairs({'x','y','selectedZone'}) do if not finite(p[k]) then p[k]=nil end end
    if p.selectedZone and (p.selectedZone<1 or p.selectedZone%1~=0) then p.selectedZone=nil end
    p.wheelScale=finite(p.wheelScale) and math.max(.7,math.min(1.4,p.wheelScale)) or 1
    p.backgroundOpacity=finite(p.backgroundOpacity) and math.max(.25,math.min(1,p.backgroundOpacity)) or .95
    if type(p.locked)~='string' then p.locked=nil end
    local q=p.pendingFeedback
    if type(q)~='table' or type(q.description)~='string' or type(q.report)~='string' then p.pendingFeedback=nil end
    return p
end
local SCHEMA=2
local function migrate(original)
    local copy={}
    if type(original)=='table' then for k,v in pairs(original) do copy[k]=v end end
    local old=copy.schemaVersion or 0
    if not finite(old) or old%1~=0 or old<0 or old>SCHEMA then error('Unsupported settings schema') end
    copy=normalize(copy)
    if old<2 and copy.locked and not copy.locked:match('^v2:') then copy.locked=nil end
    copy.schemaVersion=SCHEMA
    return copy,old
end
local migrationFailed=false
local function safeRefresh() if refresh then pcall(refresh) end end
local zoneNames={Unrestricted="Unrestricted",Current="Prefer Current Zone",Selected="Prefer Selected Zone",Only="Current Zone Only"}
local function prefs() return IQNSettings or {} end
local function zoneRank(c)
    local p=prefs(); local z=p.zoneMode
    if z=="Selected" and p.selectedZone then return c.map==p.selectedZone and 1 or 0 end
    if z=="Current" then return c.localMap and 1 or 0 end
    return 0
end
local function saveState()
    if migrationFailed then return end
    if IQNSettings then if not suspendedResume then IQNSettings.active=enabled==true; IQNSettings.locked=locked end; IQNSettings.mode=mode end
end
local notificationMode = "standard"
local lastAnnouncedQuest, lastAnnouncedStage
local function notificationStage(p)
    return p.title:find(" (turn in)",1,true) and "turn in" or "objective"
end
local feedbackReady, previousQuests, questStarts = false, {}, {}
local function writeLog(event, data)
    if not feedbackReady or not IQNFeedback.enabled then return end
    local entries=IQNFeedback.entries
    entries[#entries+1]={time=time(),version=VERSION,event=event,data=data or {}}
    local limit=IQNFeedback.limit
    if not finite(limit) then limit=2000 end
    limit=math.max(1,math.min(2000,math.floor(limit)))
    while #entries>limit do table.remove(entries,1) end
end
local function log(...) pcall(writeLog,...) end
local function feedbackInit()
    IQNFeedback=type(IQNFeedback)=='table' and IQNFeedback or {}
    local f=IQNFeedback
    if f.consentVersion~=1 then f.enabled=false; f.consentVersion=1 end
    f.enabled=f.enabled==true
    local entries={}
    if type(f.entries)=='table' then for i=math.max(1,#f.entries-1999),#f.entries do local e=f.entries[i]; if type(e)=='table' and type(e.event)=='string' then entries[#entries+1]=e end end end
    f.entries=entries; f.limit=finite(f.limit) and math.max(1,math.min(2000,math.floor(f.limit))) or 2000
    while #entries>f.limit do table.remove(entries,1) end
    if type(f.tester)~='string' then f.tester=nil end
    f.tester=f.tester or string.format('IQN-%08x',math.random(1,2147483647))
    feedbackReady=true
    log('session_start')
end
local function questSnapshot()
    local current={}
    for i=1,C_QuestLog.GetNumQuestLogEntries() do
        local q=C_QuestLog.GetInfo(i)
        if q and not q.isHeader and q.questID and q.questID>0 then
            local complete=q.isComplete==true or q.isComplete==1
            if C_QuestLog.ReadyForTurnIn then
                local ok,r=pcall(C_QuestLog.ReadyForTurnIn,q.questID)
                complete=complete or (ok and (r==true or r==1))
            end
            current[q.questID]={title=q.title,complete=complete}
        end
    end
    return current
end
local function trackQuests()
    if not feedbackReady or not IQNFeedback.enabled then return end
    local current=questSnapshot()
    for id,q in pairs(current) do
        local old=previousQuests[id]
        if not old then questStarts[id]=time(); log('quest_added',{questID=id,title=q.title}) end
        if q.complete and (not old or not old.complete) then
            log('quest_ready',{questID=id,title=q.title,elapsed=questStarts[id] and time()-questStarts[id] or nil})
        end
    end
    for id,q in pairs(previousQuests) do
        if not current[id] then log('quest_removed',{questID=id,title=q.title,wasReady=q.complete}); questStarts[id]=nil end
    end
    previousQuests=current
end
local directions={N={0,-1},NE={1,-1},E={1,0},SE={1,1},S={0,1},SW={-1,1},W={-1,0},NW={-1,-1}}
local function key(p) return string.format('v2:%d:%s:%d:%.5f:%.5f',p.questID,p.objective,p.map,p.x,p.y) end
local function say(s) print('|cff55ddffIQN:|r '..s) end
local function clear()
    if waypoint then
        local ok=pcall(function() TomTom:RemoveWaypoint(waypoint) end)
        if not ok then lastKey=nil; return false end
    end
    waypoint, lastKey, lastTitle = nil, nil, nil
    return true
end
local function scan()
    local db = QuestieLoader:ImportModule('QuestieDB')
    local zones = QuestieLoader:ImportModule('ZoneDB')
    local map = C_Map.GetBestMapForUnit('player')
    local pos = map and C_Map.GetPlayerMapPosition(map,'player')
    if not pos then return nil, 'Player position unavailable.' end
    local candidates, missing, unresolved = {}, 0, {}
    local activeQuests, nextCompletion, nextReady = {}, {}, {}
    local now=time()
    for id,expires in pairs(turnedIn) do if now>=expires then turnedIn[id]=nil end end
    local dir=directions[mode]
    if mode=='Forward' and GetPlayerFacing then
        local f=GetPlayerFacing()
        if f then dir={-math.sin(f),-math.cos(f)} end
    end
    local questID
    local function addSpawns(spawns,title,objective)
        if type(spawns) ~= 'table' then return end
        for zone,points in pairs(spawns) do
            local good,m = pcall(zones.GetUiMapIdByAreaId,zones,zone)
            if good and type(m)=='number' and m>0 and type(points)=='table' then
                for _,p in ipairs(points) do
                    if type(p)=='table' and type(p[1])=='number' and type(p[2])=='number' and p[1]>=0 and p[1]<=100 and p[2]>=0 and p[2]<=100 then
                        local x,y=p[1]/100,p[2]/100
                        -- Prefer current map; compare other maps only when player position is available there.
                        local ref=pos
                        if m~=map then
                            local ok,r=pcall(C_Map.GetPlayerMapPosition,m,'player')
                            ref=ok and r or nil
                        end
                        local d=ref and ((x-ref.x)^2+(y-ref.y)^2) or math.huge
                        local aligned, alignment=false,-2
                        if dir and m==map and d>0 then
                            alignment=((x-ref.x)*dir[1]+(y-ref.y)*dir[2])/math.sqrt(d*(dir[1]^2+dir[2]^2))
                            aligned=alignment >= 0.7071067811865476
                        end
                        candidates[#candidates+1]={map=m,x=x,y=y,title=title,questID=questID,d=d,localMap=m==map,aligned=aligned,alignment=alignment,objective=objective}
                    end
                end
            end
        end
    end
    local function add(kind,id,title)
        local query = kind == 'NPC' and db.QueryNPC or nil
        if kind=='Object' then query=db.QueryObject end
        if type(query) ~= 'function' then return end
        local ok,r = pcall(query,id,{'name','spawns'})
        if ok and type(r)=='table' then addSpawns(r[2],title..' - '..tostring(r[1] or id),'turnin:'..kind..':'..id) elseif not ok then log('quest_query_error',{questID=questID,message=tostring(r)}) end
    end
    for i=1,C_QuestLog.GetNumQuestLogEntries() do
        local info=C_QuestLog.GetInfo(i)
        if info and not info.isHeader and info.questID and info.questID>0 and not turnedIn[info.questID] then
            questID=info.questID
            activeQuests[questID]=true
            local before=#candidates
            local questOK,q=pcall(db.GetQuest,info.questID)
            if not questOK then log('quest_query_error',{questID=info.questID,message=tostring(q)}); q=nil end
            if type(q)~='table' then q=nil end
            local objectiveDetails={}
            local complete=info.isComplete==true or info.isComplete==1
            if C_QuestLog.ReadyForTurnIn then
                local ok,r=pcall(C_QuestLog.ReadyForTurnIn,info.questID)
                if ok then complete=complete or r==true or r==1 end
            end
            nextCompletion[questID]=complete
            if complete and (completionState[questID]==false or recentReady[questID]) then nextReady[questID]=true end
            if q and complete and type(q.Finisher)=='table' then
                for _,kind in ipairs({'NPC','Object'}) do
                    for _,id in ipairs(type(q.Finisher[kind])=='table' and q.Finisher[kind] or {}) do
                        if type(id)=='number' then add(kind,id,info.title..' (turn in)') end
                    end
                end
            elseif q and not complete then
                local ok,live=pcall(C_QuestLog.GetQuestObjectives,info.questID)
                local trigger=q.triggerEnd
                if ok and type(live)=='table' then
                    for _,o in ipairs(live) do
                        if not o.finished then objectiveDetails[#objectiveDetails+1]={text=o.text,type=o.type} end
                    end
                end
                -- Raw Questie objective groups: creature, object, item. Match live text
                -- before using a group entry; never assume group index is live index.
                local raw=q.ObjectiveData
                if type(db.QueryQuest)=='function' then
                    local good,r=pcall(db.QueryQuest,info.questID,{'objectives'})
                    if good and type(r)=='table' and type(r[1])=='table' then raw=r[1] end
                end
                if type(raw)=='table' and ok and type(live)=='table' then
                    for group,kind in ipairs({'NPC','Object'}) do
                        for _,entry in ipairs(type(raw[group])=='table' and raw[group] or {}) do
                            local id=type(entry)=='table' and entry[1] or entry
                            if type(id)=='number' then
                                local query=kind=='NPC' and db.QueryNPC or nil
                                if kind=='Object' then query=db.QueryObject end
                                if type(query)=='function' then
                                    local good,r=pcall(query,id,{'name','spawns'})
                                    if good and type(r)=='table' and type(r[1])=='string' then
                                        for j,o in ipairs(live) do
                                            if not o.finished and type(o.text)=='string' and o.text:lower():find(r[1]:lower(),1,true) then
                                                addSpawns(r[2],info.title..' - '..o.text,'objective:'..j); break
                                            end
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
                -- Resolve incomplete item objectives using Questie's composed database.
                if type(raw)=='table' and ok and type(live)=='table' and type(db.QueryItemSingle)=='function' then
                    local function itemField(id,field)
                        local good,value=pcall(db.QueryItemSingle,id,field)
                        if good then return value end
                        log('quest_query_error',{questID=questID,itemID=id,field=field,message=tostring(value)})
                    end
                    for _,entry in ipairs(type(raw[3])=='table' and raw[3] or {}) do
                        local id=type(entry)=='table' and entry[1] or entry
                        if type(id)=='number' then
                            local name=itemField(id,'name')
                            for j,o in ipairs(live) do
                                if not o.finished and type(name)=='string' and name~='' and type(o.text)=='string' and o.text:lower():find(name:lower(),1,true) then
                                    local seen, budget={},64
                                    local beforeItem=#candidates
                                    local function sources(item,depth)
                                        if depth>4 or budget<=0 or seen[item] then return end
                                        seen[item]=true; budget=budget-1
                                        for _,field in ipairs({'npcDrops','objectDrops'}) do
                                            local ids=itemField(item,field)
                                            local query=field=='npcDrops' and db.QueryNPC or nil
                                            if field=='objectDrops' then query=db.QueryObject end
                                            if type(ids)=='table' and type(query)=='function' then
                                                for _,source in ipairs(ids) do
                                                    if type(source)=='number' then
                                                        local good,r=pcall(query,source,{'name','spawns'})
                                                        if good and type(r)=='table' then addSpawns(r[2],info.title..' - '..o.text,'objective:'..j) end
                                                    end
                                                end
                                            end
                                        end
                                        local containers=itemField(item,'itemDrops')
                                        if type(containers)=='table' then for _,child in ipairs(containers) do if type(child)=='number' then sources(child,depth+1) end end end
                                    end
                                    sources(id,0)
                                    if #candidates==beforeItem then objectiveDetails[#objectiveDetails+1]={type='item_source_missing',text=name,itemID=id} end
                                    break
                                end
                            end
                        end
                    end
                end
                if type(trigger)=='table' then
                    local finished=false
                    if ok and type(live)=='table' then
                        for _,o in ipairs(live) do
                            if o.text==trigger[1] and o.finished then finished=true end
                        end
                    end
                    if not finished then addSpawns(trigger[2],info.title..' - '..tostring(trigger[1] or 'Explore'),'explore') end
                end
                for j,obj in ipairs(type(q.objectives)=='table' and q.objectives or {}) do
                    local progress=ok and type(live)=='table' and live[j]
                    if type(obj)=='table' and type(progress)=='table' and progress.finished==false then
                        addSpawns(obj.spawnList,info.title..' - '..tostring(progress.text or 'Objective'),'objective:'..j)
                    end
                end
            end
            if #candidates==before then missing=missing+1; unresolved[#unresolved+1]={questID=info.questID,title=info.title,objectives=objectiveDetails,complete=complete} end
        end
    end
    local available,unique={},{}
    for i=#candidates,1,-1 do local k=key(candidates[i]); if unique[k] then table.remove(candidates,i) else unique[k]=true end end
    if prefs().zoneMode=="Only" then
        for i=#candidates,1,-1 do if not candidates[i].localMap then table.remove(candidates,i) end end
    end
    for _,c in ipairs(candidates) do available[key(c)]=true end
    if locked and not available[locked] then locked=nil end
    for k in pairs(skipped) do if not activeQuests[k] then skipped[k]=nil end end
    local eligible={}; local activeCount,navigableCount=0,0
    for _ in pairs(activeQuests) do activeCount=activeCount+1 end
    for _,c in ipairs(candidates) do if not eligible[c.questID] then eligible[c.questID]=true; navigableCount=navigableCount+1 end end
    local any=false; for id in pairs(eligible) do if not skipped[id] then any=true end end
    if not any then skipped={} end
    for _,c in ipairs(candidates) do
        c.priorityTurnIn = nextReady[c.questID]==true and c.objective:match('^turnin:')~=nil and (mode=='Auto' or c.aligned)
    end
    table.sort(candidates,function(a,b)
        if locked and (key(a)==locked)~=(key(b)==locked) then return key(a)==locked end
        if (not skipped[a.questID])~=(not skipped[b.questID]) then return not skipped[a.questID] end
        if zoneRank(a)~=zoneRank(b) then return zoneRank(a)>zoneRank(b) end
        if a.aligned~=b.aligned then return a.aligned end
        if a.priorityTurnIn~=b.priorityTurnIn then return a.priorityTurnIn end
        if a.localMap~=b.localMap then return a.localMap end
        if a.aligned and b.aligned and a.alignment~=b.alignment then return a.alignment>b.alignment end
        if (a.d<math.huge)~=(b.d<math.huge) then return a.d<math.huge end
        if a.map~=b.map then return a.map<b.map end
        if a.d~=b.d then return a.d<b.d end
        if a.title~=b.title then return a.title<b.title end
        if a.x~=b.x then return a.x<b.x end
        if a.y~=b.y then return a.y<b.y end
        return key(a)<key(b)
    end)
    completionState,recentReady=nextCompletion,nextReady
    return candidates,missing,unresolved,activeCount,navigableCount
end
local function distance(p)
    if p.d == math.huge then return 'unknown' end
    return string.format('%.2f map-coordinate units', math.sqrt(p.d)*100)
end
local function reasonFor(list)
    local p, r = list[1], list[2]
    if not p then return 'No supported destination' end
    local reason
    if locked==key(p) then reason='Locked destination'
    elseif r and skipped[r.questID] and not skipped[p.questID] then reason='Skipped alternative'
    elseif r and zoneRank(p)~=zoneRank(r) then reason='Zone preference: '..zoneNames[prefs().zoneMode]
    elseif r and p.aligned~=r.aligned then reason='Directional preference: '..mode
    elseif r and p.priorityTurnIn~=r.priorityTurnIn then reason='Recently completed quest: turn in'
    elseif not r then reason='Only supported destination'
    elseif p.localMap ~= r.localMap then reason='Current-zone preference'
    elseif p.aligned and r.aligned and p.alignment~=r.alignment then reason='Closer directional alignment: '..mode
    elseif (p.d<math.huge)~=(r.d<math.huge) then reason='Known player position on destination map'
    elseif p.map ~= r.map then reason='Map ID fallback (not a travel-distance comparison)'
    elseif p.d < r.d then reason='Nearest estimated destination on this map'
    else reason='Equal or unknown distance; deterministic title/coordinate tie-break' end
    return reason
end
local function describe(p)
    if not p then return nil end
    return {questID=p.questID,title=p.title,map=p.map,x=p.x,y=p.y,distance=distance(p),aligned=p.aligned,alignment=p.alignment,objective=p.objective,localMap=p.localMap}
end
local function reportUnresolved()
    for _,q in ipairs(lastUnresolved or {}) do
        say('Unresolved: '..q.questID..' '..q.title..(q.complete and ' (turn in)' or ''))
        for _,o in ipairs(q.objectives) do say('  '..tostring(o.type or 'unknown')..': '..tostring(o.text or '?')) end
    end
end
local function explain(list, missing, detailed)
    local p,r=list[1],list[2]
    if not p then say((prefs().zoneMode=='Only' and 'No supported destinations in current zone; unresolved quests: ' or 'No supported destinations; unresolved quests: ')..missing); if detailed then reportUnresolved() end; return end
    local reason=reasonFor(list)
    say('Mode: '..mode..' | Selected: '..p.title..' | '..reason..' | Distance: '..distance(p))
    if r then say('Next ranked: '..r.title..' | Distance: '..distance(r)) end
    if detailed then
        for i,c in ipairs(list) do
            say(string.format('#%d %s | Map %d | %s | %s',i,c.title,c.map,(c.localMap and 'current zone' or 'other zone')..(c.aligned and ', aligned' or '')..(skipped[c.questID] and ', skipped' or ''),distance(c)))
        end
        reportUnresolved(); say('Unresolved quests: '..missing..'. Rewards and travel time are not scored.')
    end
end
local lastIssue
local lastError, lastErrorTime
local function warn(message)
    local now=time()
    if message~=lastError or not lastErrorTime or now-lastErrorTime>=10 then say(message); lastError=message; lastErrorTime=now end
end
local function update(verbose)
    if loginPending or migrationFailed then return end
    local ok,list,missing,unresolved,activeCount,navigableCount=pcall(scan)
    if not ok or not list then
        local message=not ok and tostring(list) or tostring(missing)
        log('scan_error',{message=message}); lastReport,lastMissing,lastUnresolved=nil,nil,nil
        if not clear() then warn('Unable to remove previous waypoint; check TomTom.') end
        safeRefresh(); if not ok or verbose then warn('Scan unavailable: '..message) end; return
    end
    local issue=tostring(missing)..':'..tostring(#list)..':'..tostring(activeCount)..':'..tostring(navigableCount)
    for _,q in ipairs(unresolved) do issue=issue..':'..q.questID end
    if issue~=lastIssue then
        log('scan_status',{candidates=#list,activeQuests=activeCount,navigableQuests=navigableCount,unresolved=missing,quests=unresolved}); lastIssue=issue
    end
    lastReport,lastMissing,lastUnresolved=list,missing,unresolved
    saveState()
    safeRefresh()
    local p=list[1]
    if not p then if not clear() then warn('Unable to remove previous waypoint; check TomTom.') end; lastAnnouncedQuest,lastAnnouncedStage=nil,nil; if verbose then say('No supported destinations. Unresolved quests: '..missing); reportUnresolved() end; return end
    local destinationKey=key(p)
    if waypoint and TomTom and type(TomTom.IsValidWaypoint)=='function' then
        local validOK,valid=pcall(TomTom.IsValidWaypoint,TomTom,waypoint)
        if validOK and valid==false then waypoint,lastKey,lastTitle=nil,nil,nil; log('navigation_recovery',{trigger='invalid_waypoint'}) end
    end
    if destinationKey==lastKey and (p.title~=lastTitle or verbose) then
        local ok=pcall(function() TomTom:SetCrazyArrow(waypoint,10,p.title) end)
        if ok then lastTitle=p.title else warn('Unable to refresh TomTom arrow label.') end
    end
    if destinationKey~=lastKey then
        if not clear() then warn('Unable to remove previous waypoint; check TomTom.'); return end
        local added,result=pcall(function() return TomTom:AddWaypoint(p.map,p.x,p.y,{title='IQN: '..p.title,persistent=false,cleardistance=0}) end)
        if added then waypoint=result end
        if not waypoint then warn('Unable to create waypoint; use Start / Scan to retry.'); return end
        local arrowOK=pcall(function() TomTom:SetCrazyArrow(waypoint,10,p.title) end)
        if not arrowOK then clear(); warn('Unable to activate TomTom arrow.'); return end
        if waypoint then lastKey=destinationKey; lastTitle=p.title; log('recommendation',{mode=mode,selected=describe(p),alternative=describe(list[2]),reason=reasonFor(list),candidates=#list,unresolved=missing}); local stage=notificationStage(p)
            if verbose or notificationMode=='verbose' or (notificationMode=='standard' and (lastAnnouncedQuest~=p.questID or lastAnnouncedStage~=stage)) then
                explain(list,missing,false)
            end
            lastAnnouncedQuest,lastAnnouncedStage=p.questID,stage
        end
    end
    safeRefresh()
    if verbose then say('Candidate locations: '..#list..'; navigable quests: '..navigableCount..'/'..activeCount..'; unresolved quests: '..missing) end
end
SLASH_IQN1='/iqn'
SlashCmdList.IQN=function(msg)
    local raw=msg:match('^%s*(.-)%s*$')
    msg=msg:lower():match('^%s*(.-)%s*$')
    if msg=='chat' then say('Notifications: '..notificationMode..'. /iqn chat silent|standard|verbose')
    elseif msg=='chat silent' or msg=='chat standard' or msg=='chat verbose' then
        notificationMode=msg:sub(6); IQNSettings=IQNSettings or {}; IQNSettings.notificationMode=notificationMode
        say('Notifications: '..notificationMode); safeRefresh()
    elseif msg=='submit' or msg=='feedback submit' then if showFeedback then showFeedback() end
    elseif msg=='feedback on' then
        IQNFeedback.enabled=true; local ok,snapshot=pcall(questSnapshot); previousQuests=ok and snapshot or {}; questStarts={}; lastIssue=nil
        log('feedback_enabled',{mode=mode,selected=describe(lastReport and lastReport[1])}); say('Feedback enabled.'); safeRefresh()
    elseif msg=='feedback off' then log('feedback_disabled'); IQNFeedback.enabled=false; say('Feedback disabled.'); safeRefresh()
    elseif msg=='feedback' then say('Feedback '..(IQNFeedback.enabled and 'ON' or 'OFF')..'; '..#IQNFeedback.entries..' entries. /iqn feedback on|off; /iqn rate good|bad; /iqn note TEXT; /iqn feedback clear confirm')
    elseif msg=='feedback clear confirm' then IQNFeedback.entries={}; say('Feedback log cleared.')
    elseif msg=='rate good' or msg=='rate bad' then
        if IQNFeedback.enabled then log('rating',{rating=msg:sub(6),selected=describe(lastReport and lastReport[1])}); say('Rating recorded.') else say('Enable feedback first.') end
    elseif msg:sub(1,5)=='note ' then
        if IQNFeedback.enabled then log('note',{text=raw:sub(6,505),selected=describe(lastReport and lastReport[1])}); say('Note recorded.') else say('Enable feedback first.') end
    elseif msg=='stop' then log('navigation_stop'); enabled=false; suspendedResume=false; loginPending=false; loginGeneration=loginGeneration+1; locked=nil; skipped={}; saveState(); if not clear() then warn('Unable to remove previous waypoint; check TomTom.') end; lastAnnouncedQuest,lastAnnouncedStage=nil,nil; lastReport=nil; safeRefresh(); say('Stopped.')
    elseif msg=='start' or msg=='scan' or msg=='' then enabled=true; suspendedResume=false; saveState(); update(true)
    elseif msg=='tutorial' then if showTutorial then showTutorial() end
    elseif msg=='config' then if toggleConfig then toggleConfig() end
    elseif msg=='panel' then if panel:IsShown() then panel:Hide() else panel:Show() end
    elseif msg=='why' then
        if lastReport then explain(lastReport,lastMissing,true) else say('No recent scan. Type /iqn start.') end
    else say('/iqn start | /iqn scan | /iqn stop | /iqn why | /iqn panel | /iqn feedback | /iqn chat | /iqn config') end
end
frame:RegisterEvent('PLAYER_LOGIN')
frame:RegisterEvent('QUEST_LOG_UPDATE')
frame:RegisterEvent('QUEST_TURNED_IN')
frame:RegisterEvent('PLAYER_LOGOUT')
frame:RegisterEvent('ZONE_CHANGED_NEW_AREA')
frame:SetScript('OnEvent',function(_,event,questID)
    if event=='PLAYER_LOGIN' then
        feedbackInit(); if IQNFeedback.enabled then local ok,snapshot=pcall(questSnapshot); if ok then previousQuests=snapshot end end
        -- Migrate existing account preferences once, then use independent character copies.
        local ok,account,oldAccount=pcall(migrate,IQNSettings)
        local good,character,oldSchema=pcall(migrate,IQNCharacterSettings)
        if not ok or not good then migrationFailed=true; enabled=false; legacySettings=IQNSettings; IQNSettings={}; say('Settings migration blocked; saved settings retained.'); return end
        local previousVersion=character.lastInitializedVersion
        IQNSettings=account; IQNCharacterSettings=character
        if not IQNCharacterSettings.initialized then
            for _,k in ipairs({'mode','zoneMode','selectedZone','point','x','y','hidden','notificationMode','theme','backgroundOpacity','menuStyle','wheelScale','hideCombat','resumeLogin'}) do if IQNSettings[k]~=nil then IQNCharacterSettings[k]=IQNSettings[k] end end
            IQNCharacterSettings.initialized=true
        end
        legacySettings=IQNSettings; IQNSettings=IQNCharacterSettings
        notificationMode=IQNSettings.notificationMode or 'standard'
        if notificationMode~='silent' and notificationMode~='standard' and notificationMode~='verbose' then notificationMode='standard' end
        mode=IQNSettings.mode or 'Auto'; if mode~='Auto' and mode~='Forward' and not directions[mode] then mode='Auto' end
        if not zoneNames[IQNSettings.zoneMode] then IQNSettings.zoneMode='Unrestricted' end
        if IQNSettings.point then panel:ClearAllPoints(); panel:SetPoint(IQNSettings.point,UIParent,IQNSettings.point,IQNSettings.x or 0,IQNSettings.y or 0) end
        if IQNSettings.hidden then panel:Hide() end
        suspendedResume=IQNSettings.resumeLogin==false
        enabled=not suspendedResume and IQNSettings.active~=false
        locked=enabled and IQNSettings.locked or nil
        if locked and not locked:match("^v2:") then locked=nil end
        loginPending=enabled; loginGeneration=loginGeneration+1
        local generation=loginGeneration
        local function ready(attempt)
            if generation~=loginGeneration or not enabled then return end
            local ok,result=pcall(function()
                local m=C_Map.GetBestMapForUnit('player')
                return m and C_Map.GetPlayerMapPosition(m,'player') and QuestieLoader:ImportModule('QuestieDB') and QuestieLoader:ImportModule('ZoneDB') and TomTom and TomTom.AddWaypoint and TomTom.SetCrazyArrow and TomTom.RemoveWaypoint and C_QuestLog.GetNumQuestLogEntries()~=nil
            end)
            if ok and result then loginPending=false; update(false)
            elseif attempt<30 then C_Timer.After(1,function() ready(attempt+1) end)
            else loginPending=false; say('Login initialization delayed. Use Start / Scan if navigation does not resume.') end
        end
        IQNSettings.lastInitializedVersion=VERSION
        if previousVersion~=VERSION then log('version_upgrade',{previous=previousVersion,current=VERSION,oldSchema=oldSchema,newSchema=SCHEMA}); say('Settings schema '..SCHEMA..' initialized; compatible preferences retained.') end
        safeRefresh(); say(VERSION..' loaded. /iqn tutorial for help.')
        if enabled then C_Timer.After(2,function() ready(1) end) end
        if not IQNSettings.tutorialSeen then C_Timer.After(3,function() if not IQNSettings.tutorialSeen then showTutorial() end end) end
    elseif event=='PLAYER_LOGOUT' then if migrationFailed then IQNSettings=legacySettings; return end; saveState(); log('session_end'); IQNSettings=legacySettings or IQNSettings
    elseif event=='QUEST_TURNED_IN' then
        if type(questID)=='number' then turnedIn[questID]=time()+3; completionState[questID]=nil; recentReady[questID]=nil end
        log('quest_turned_in',{questID=questID,elapsed=questStarts[questID] and time()-questStarts[questID] or nil})
        if enabled and not retryPending and C_Timer and C_Timer.After then
            retryPending=true
            C_Timer.After(1,function() retryPending=false; if enabled then log('navigation_recovery',{trigger='quest_turn_in'}); update(false) end end)
        end
        if enabled and C_Timer and C_Timer.After then C_Timer.After(3,function() if enabled then update(false) end end) end
    else if event=='QUEST_LOG_UPDATE' then pcall(trackQuests) end; if enabled then update(false) end end
end)

-- Independent navigation controls; no protected gameplay actions.
panel=CreateFrame('Frame','IQNNavigationPanel',UIParent,'BackdropTemplate')
panel:SetSize(300,230)
panel:SetPoint('CENTER',UIParent,'CENTER',280,0)
panel:SetClampedToScreen(true)
panel:SetMovable(true)
panel:EnableMouse(true)
panel:RegisterForDrag('LeftButton')
panel:SetScript('OnDragStart',function(self) self:StartMoving() end)
panel:SetScript('OnDragStop',function(self)
    self:StopMovingOrSizing()
    local p,_,_,x,y=self:GetPoint()
    IQNSettings=IQNSettings or {}; IQNSettings.point=p; IQNSettings.x=x; IQNSettings.y=y
end)
if panel.SetBackdrop then panel:SetBackdrop({bgFile='Interface\\Buttons\\WHITE8X8',edgeFile='Interface\\Tooltips\\UI-Tooltip-Border',edgeSize=12}); panel:SetBackdropColor(0.04,0.07,0.1,0.95) end
local heading=panel:CreateFontString(nil,'OVERLAY','GameFontNormalLarge')
heading:SetPoint('TOPLEFT',12,-9); heading:SetText('IQN Navigation')
local status=panel:CreateFontString(nil,'OVERLAY','GameFontHighlightSmall')
status:SetPoint('TOPLEFT',12,-39); status:SetWidth(276); status:SetJustifyH('LEFT')
local buttons={}
local function button(label,x,y,w,fn)
    local b=CreateFrame('Button',nil,panel,'UIPanelButtonTemplate')
    b:SetSize(w,24); b:SetPoint('TOPLEFT',x,y); b:SetText(label); b:SetScript('OnClick',fn); buttons[#buttons+1]=b; return b
end
local function selectMode(m)
    local before=describe(lastReport and lastReport[1]); local oldMode=mode
    mode=m; IQNSettings=IQNSettings or {}; IQNSettings.mode=m; locked=nil; skipped={}; enabled=true; suspendedResume=false; saveState(); update(true)
    log('direction_override',{previousMode=oldMode,mode=m,before=before,after=describe(lastReport and lastReport[1])})
end
local compass={{'NW','N','NE'},{'W','Auto','E'},{'SW','S','SE'}}
for row,items in ipairs(compass) do for col,m in ipairs(items) do
    local choice=m; button(choice,12+(col-1)*58,-76-(row-1)*27,55,function() selectMode(choice) end)
end end
button('Forward',190,-76,98,function() selectMode('Forward') end)
button('Next quest',190,-103,98,function()
    if not lastReport or not lastReport[1] then return end
    local before=describe(lastReport[1]); locked=nil; local id=lastReport[1].questID
    skipped[id]=true
    local any=false; for _,c in ipairs(lastReport) do if not skipped[c.questID] then any=true end end
    if not any then skipped={} end
    update(true)
    log('skip',{before=before,after=describe(lastReport and lastReport[1])})
end)
local lockButton=button('Lock target',190,-130,98,function()
    if locked then locked=nil elseif lastReport and lastReport[1] then locked=key(lastReport[1]) end
    log('lock_change',{locked=locked~=nil,selected=describe(lastReport and lastReport[1])})
    if enabled then update(true) else refresh() end
end)
button('Start / Scan',12,-166,100,function() enabled=true; suspendedResume=false; saveState(); update(true) end)
button('Why?',116,-166,80,function() if lastReport then explain(lastReport,lastMissing,true) end end)
button('Stop',200,-166,88,function() SlashCmdList.IQN('stop') end)
-- Appearance and preferences are isolated from navigation.
local themes={
    Slate={0.045,0.075,0.11,0.35,0.65,0.85},
    Parchment={0.22,0.15,0.08,0.86,0.67,0.32},
    Forest={0.035,0.13,0.09,0.35,0.72,0.48},
    Midnight={0.025,0.025,0.045,0.63,0.52,0.86},
}
local config=CreateFrame('Frame','IQNConfigurationPanel',UIParent,'BackdropTemplate')
config:SetSize(300,478); config:SetPoint('CENTER',UIParent,'CENTER',-40,0)
config:SetClampedToScreen(true); config:SetFrameStrata('DIALOG'); config:EnableMouse(true)
config:SetMovable(true); config:RegisterForDrag('LeftButton')
config:SetScript('OnDragStart',function(self) self:StartMoving() end)
config:SetScript('OnDragStop',function(self) self:StopMovingOrSizing() end)
config:Hide()
local function decorate(f)
    if f.SetBackdrop then f:SetBackdrop({bgFile='Interface\\Buttons\\WHITE8X8',edgeFile='Interface\\Tooltips\\UI-Tooltip-Border',edgeSize=12}) end
    local strip=f:CreateTexture(nil,'ARTWORK'); strip:SetPoint('TOPLEFT',8,-31); strip:SetPoint('TOPRIGHT',-8,-31); strip:SetHeight(2)
    return strip
end
local panelStrip,configStrip=decorate(panel),decorate(config)
local function appearance()
    local prefs=IQNSettings or {}
    local t=themes[prefs.theme] or themes.Slate
    local opacity=math.max(0.25,math.min(1,tonumber(prefs.backgroundOpacity) or 0.95))
    for _,f in ipairs({panel,config}) do
        if f.SetBackdropColor then f:SetBackdropColor(t[1],t[2],t[3],opacity); f:SetBackdropBorderColor(t[4],t[5],t[6],1) end
    end
    panelStrip:SetColorTexture(t[4],t[5],t[6],0.85); configStrip:SetColorTexture(t[4],t[5],t[6],0.85)
end
local function configText(text,x,y)
    local f=config:CreateFontString(nil,'OVERLAY','GameFontNormal'); f:SetPoint('TOPLEFT',x,y); f:SetText(text); return f
end
local function configButton(label,x,y,w,fn)
    local b=CreateFrame('Button',nil,config,'UIPanelButtonTemplate'); b:SetSize(w,24); b:SetPoint('TOPLEFT',x,y); b:SetText(label); b:SetScript('OnClick',fn); return b
end
configText('IQN Settings | MysticModifier',12,-10)
configButton('X',264,-5,24,function() config:Hide() end)
configText('Chat notifications',12,-43)
local chatButton=configButton('Standard',12,-61,276,function()
    SlashCmdList.IQN('chat '..(({standard='silent',silent='verbose',verbose='standard'})[notificationMode]))
end)
configText('Local testing feedback',12,-94)
local feedbackButton=configButton('Feedback',12,-112,132,function() if feedbackReady then SlashCmdList.IQN(IQNFeedback.enabled and 'feedback off' or 'feedback on') end end)
configButton('Submit Feedback',150,-112,138,function() if showFeedback then showFeedback() end end)
configText('Background theme',12,-145)
local themeButton=configButton('Slate',12,-163,276,function()
    IQNSettings=IQNSettings or {}; IQNSettings.theme=({Slate='Parchment',Parchment='Forest',Forest='Midnight',Midnight='Slate'})[IQNSettings.theme or 'Slate'] or 'Slate'; refresh()
end)
local opacityLabel=configText('Background opacity',12,-197)
local function changeOpacity(delta)
    IQNSettings=IQNSettings or {}; IQNSettings.backgroundOpacity=math.max(0.25,math.min(1,(tonumber(IQNSettings.backgroundOpacity) or 0.95)+delta)); refresh()
end
configButton('-',12,-218,45,function() changeOpacity(-0.10) end)
configButton('+',63,-218,45,function() changeOpacity(0.10) end)
configButton('Reset appearance',116,-218,172,function() IQNSettings=IQNSettings or {}; IQNSettings.theme='Slate'; IQNSettings.backgroundOpacity=0.95; refresh() end)
toggleConfig=function() if config:IsShown() then config:Hide() else refresh(); config:Show() end end
local styleButton=configButton('Menu: Radial',12,-252,276,function()
    IQNSettings=IQNSettings or {}; IQNSettings.menuStyle=({Radial='Classic',Classic='Compact',Compact='Radial'})[IQNSettings.menuStyle or 'Radial'] or 'Radial'; refresh()
end)
local combatButton=configButton('Hide in combat: ON',12,-282,276,function()
    IQNSettings=IQNSettings or {}; IQNSettings.hideCombat=IQNSettings.hideCombat==false; refresh()
end)
configButton('-',12,-312,45,function() IQNSettings=IQNSettings or {}; IQNSettings.wheelScale=math.max(0.7,(IQNSettings.wheelScale or 1)-0.1); refresh() end)
configButton('+',63,-312,45,function() IQNSettings=IQNSettings or {}; IQNSettings.wheelScale=math.min(1.4,(IQNSettings.wheelScale or 1)+0.1); refresh() end)
local scaleLabel=configText('Wheel size: 100%',120,-317)
local resumeButton=configButton('Resume on login',12,-344,276,function()
    IQNSettings.resumeLogin=IQNSettings.resumeLogin==false; refresh()
end)
local zoneButton=configButton('Zone: Unrestricted',12,-374,276,function()
    local p=IQNSettings; p.zoneMode=({Unrestricted='Current',Current='Selected',Selected='Only',Only='Unrestricted'})[p.zoneMode or 'Unrestricted']
    if p.zoneMode=='Selected' and not p.selectedZone then p.selectedZone=C_Map.GetBestMapForUnit('player') end
    skipped={}; if enabled then update(false) end; refresh()
end)
local selectedButton=configButton('Set selected zone to here',12,-404,276,function()
    local m=C_Map.GetBestMapForUnit('player'); if m then IQNSettings.selectedZone=m; skipped={}; if enabled then update(false) end; refresh() end
end)
configButton('Open tutorial',12,-434,276,function() showTutorial() end)

-- Manual feedback is independent of automatic diagnostic logging.
do
    local categories={'Bug report','Navigation issue','Feature request','General feedback','Compliment'}
    local category, include, generated = 1, false, false
    local output
    local function invalidate() generated=false; if output then output:SetText('') end end
    local f=CreateFrame('Frame','IQNSubmitFeedbackPanel',UIParent,'BackdropTemplate')
    f:SetSize(510,440); f:SetPoint('CENTER'); f:SetFrameStrata('DIALOG'); f:SetFrameLevel(config:GetFrameLevel()+10)
    f:SetClampedToScreen(true); f:EnableMouse(true); f:SetMovable(true); f:RegisterForDrag('LeftButton')
    f:SetScript('OnDragStart',function(self) self:StartMoving() end)
    f:SetScript('OnDragStop',function(self) self:StopMovingOrSizing() end)
    f:Hide(); decorate(f)
    if f.SetBackdropColor then f:SetBackdropColor(.045,.075,.11,.98); f:SetBackdropBorderColor(.85,.67,.32,1) end
    local function label(text,x,y,w)
        local l=f:CreateFontString(nil,'OVERLAY','GameFontHighlightSmall'); l:SetPoint('TOPLEFT',x,y); l:SetWidth(w or 480); l:SetJustifyH('LEFT'); l:SetText(text); return l
    end
    local function btn(text,x,y,w,fn)
        local b=CreateFrame('Button',nil,f,'UIPanelButtonTemplate'); b:SetSize(w,24); b:SetPoint('TOPLEFT',x,y); b:SetText(text); b:SetScript('OnClick',fn); return b
    end
    local function field(name,y,height,max)
        local sc=CreateFrame('ScrollFrame',name,f,'UIPanelScrollFrameTemplate'); sc:SetPoint('TOPLEFT',16,y); sc:SetSize(454,height)
        local e=CreateFrame('EditBox',nil,sc); e:SetMultiLine(true); e:SetAutoFocus(false); e:SetFontObject(ChatFontNormal); e:SetWidth(448); e:SetHeight(height); e:SetMaxLetters(max); e:SetTextInsets(4,4,4,4)
        sc:SetScrollChild(e); e:SetScript('OnEscapePressed',function(self) self:ClearFocus() end)
        e:SetScript('OnCursorChanged',function(_,x,cy,w,h)
            local top=-cy; local offset=sc:GetVerticalScroll()
            if top<offset then sc:SetVerticalScroll(math.max(0,top)) elseif top+h>offset+height then sc:SetVerticalScroll(math.max(0,top+h-height)) end
        end)
        sc:EnableMouse(true); sc:SetScript('OnMouseDown',function() e:SetFocus() end)
        return e
    end
    label('IQN - Submit Feedback',16,-12)
    btn('X',474,-5,24,function() f:Hide() end)
    local cat=btn(categories[1],16,-40,230,function(self) category=category%#categories+1; self:SetText(categories[category]); invalidate() end)
    local diag=btn('Diagnostics: OFF',254,-40,240,function(self) include=not include; self:SetText('Diagnostics: '..(include and 'ON' or 'OFF')); invalidate() end)
    label('Describe the issue and steps. Do not include personal information.',16,-72)
    local input=field('IQNFeedbackDescriptionScroll',-92,82,2000)
    label('Optional diagnostics include level/class, zone, target, settings and recent event types. No names or raw notes.',16,-180)
    local status=label('Generate a report, review it, then copy it manually.',16,-222)
    output=field('IQNFeedbackReportScroll',-242,100,12000)
    local function clean(v) return tostring(v or 'Unknown'):gsub('|','/'):gsub('[\r\n]',' ') end
    local function report()
        local description=input:GetText():match('^%s*(.-)%s*$')
        if description=='' then status:SetText('Enter a description first.'); return false end
        local lines={'IQN Feedback','Version: '..VERSION,'Category: '..categories[category],'','Description:',description}
        if include then
            local p=prefs(); local target=enabled and waypoint and lastReport and lastReport[1]
            local _,class=UnitClass('player')
            local map=C_Map.GetBestMapForUnit('player'); local info=map and C_Map.GetMapInfo and C_Map.GetMapInfo(map)
            local extra={'','Diagnostics:','Level/class: '..clean(UnitLevel('player'))..' / '..clean(class),'Zone: '..clean(info and info.name),'Navigation: '..(enabled and 'Active' or 'Stopped'),'Mode: '..clean(mode),'Zone preference: '..clean(zoneNames[p.zoneMode]),'Selected map: '..clean(p.selectedZone),'Locked: '..(locked and 'Yes' or 'No'),'Target: '..(target and (clean(target.title)..' (quest '..clean(target.questID)..', map '..clean(target.map)..')') or 'None'),'Local logging: '..(IQNFeedback.enabled and 'ON' or 'OFF')}
            for _,line in ipairs(extra) do lines[#lines+1]=line end
            if IQNFeedback.enabled then
                local events=IQNFeedback.entries or {}; local kinds={}
                for i=math.max(1,#events-9),#events do kinds[#kinds+1]=clean(events[i].event) end
                lines[#lines+1]='Recent local event types (account-wide): '..table.concat(kinds,', ')
            end
        end
        output:SetText(table.concat(lines,'\n')); generated=true; status:SetText('Review report. Select report and press Ctrl+C to copy.'); return true
    end
    input:SetScript('OnTextChanged',function() invalidate() end)
    btn('Generate report',16,-350,150,report)
    btn('Select report',174,-350,150,function() if not generated and not report() then return end; output:SetFocus(); output:HighlightText(); status:SetText('Press Ctrl+C, then paste into email or Discord.') end)
    btn('Save pending',332,-350,162,function()
        if not report() then return end
        IQNCharacterSettings.pendingFeedback={description=input:GetText(),category=category,diagnostics=include,report=output:GetText()}
        status:SetText('Pending report saved locally. Log out normally to persist it.')
    end)
    btn('Clear pending',16,-380,150,function()
        IQNCharacterSettings.pendingFeedback=nil; input:SetText(''); output:SetText(''); generated=false; include=false; category=1; cat:SetText(categories[1]); diag:SetText('Diagnostics: OFF'); status:SetText('Pending report cleared.')
    end)
    local email=CreateFrame('EditBox',nil,f,'InputBoxTemplate'); email:SetSize(310,24); email:SetPoint('TOPLEFT',180,-380); email:SetAutoFocus(false); email:SetText('privateevil01@gmail.com'); email:SetScript('OnEditFocusGained',function(self) self:HighlightText() end); email:SetScript('OnEscapePressed',function(self) self:ClearFocus() end)
    label('Discord: discord.gg/tt62vMgSmm | Review before sharing. Nothing is sent automatically.',16,-412)
    showFeedback=function()
        if not feedbackReady or not IQNCharacterSettings then return end
        if f:IsShown() then f:Hide(); return end
        if prefs().hideCombat~=false and UnitAffectingCombat('player') then say('Feedback is available after combat.'); return end
        local pending=IQNCharacterSettings.pendingFeedback
        if pending and not f.iqnOpened then
            category=tonumber(pending.category) or 1; if not categories[category] then category=1 end
            include=pending.diagnostics==true; input:SetText(pending.description or ''); output:SetText(''); generated=false
            status:SetText('Saved description loaded. Regenerate and review before sharing.')
        end
        f.iqnOpened=true; cat:SetText(categories[category]); diag:SetText('Diagnostics: '..(include and 'ON' or 'OFF')); f:Show()
    end
    local combat=CreateFrame('Frame'); combat:RegisterEvent('PLAYER_REGEN_DISABLED'); combat:SetScript('OnEvent',function() if prefs().hideCombat~=false then f:Hide() end end)
end

local tutorial=CreateFrame('Frame','IQNTutorialPanel',UIParent,'BackdropTemplate')
tutorial:SetSize(390,230); tutorial:SetPoint('CENTER'); tutorial:SetFrameStrata('DIALOG'); tutorial:SetClampedToScreen(true); tutorial:EnableMouse(true); tutorial:Hide()
if tutorial.SetBackdrop then tutorial:SetBackdrop({bgFile='Interface\\Buttons\\WHITE8X8',edgeFile='Interface\\Tooltips\\UI-Tooltip-Border',edgeSize=14}); tutorial:SetBackdropColor(.045,.075,.11,.98); tutorial:SetBackdropBorderColor(.85,.67,.32,1) end
local pages={
 {'Start and stop','Start / Scan enables navigation. Stop clears IQN navigation. Active navigation can resume on login.'},
 {'Choose your direction','Select a compass direction to favor travel that way, Auto for automatic ranking, or Forward to favor your facing.'},
 {'Change or lock a target','Next quest skips the current quest. Lock target keeps the selected destination while it remains valid.'},
 {'Understand decisions','Why? explains the ranking and lists unresolved quests.'},
 {'Zone preferences','Settings offers Unrestricted, Prefer Current Zone, Prefer Selected Zone and Current Zone Only. Set selected zone to here captures your current map.'},
 {'Settings and feedback','Settings controls appearance, chat, login resumption and local testing feedback. Submit Feedback prepares a copy-ready report for email or Discord. Nothing is sent automatically.'}
}
local page=1
local title=tutorial:CreateFontString(nil,'OVERLAY','GameFontNormalLarge'); title:SetPoint('TOP',0,-18)
local body=tutorial:CreateFontString(nil,'OVERLAY','GameFontHighlight'); body:SetPoint('TOPLEFT',20,-55); body:SetWidth(350); body:SetJustifyH('LEFT')
local function tutButton(label,x,fn)
    local b=CreateFrame('Button',nil,tutorial,'UIPanelButtonTemplate'); b:SetSize(110,26); b:SetPoint('BOTTOMLEFT',x,15); b:SetText(label); b:SetScript('OnClick',fn); return b
end
local function closeTutorial() IQNSettings.tutorialSeen=true; tutorial:Hide() end
local nextPage
local function renderPage() title:SetText(page..' / '..#pages..' - '..pages[page][1]); body:SetText(pages[page][2]); nextPage:SetText(page==#pages and 'Finish' or 'Next') end
tutButton('Back',15,function() page=math.max(1,page-1); renderPage() end)
tutButton('Skip',140,closeTutorial)
nextPage=tutButton('Next',265,function() if page==#pages then closeTutorial() else page=page+1; renderPage() end end)
showTutorial=function() page=1; renderPage(); tutorial:Show() end
configButton=nil
local settingsButton=CreateFrame('Button',nil,panel,'UIPanelButtonTemplate')
settingsButton:SetSize(76,24); settingsButton:SetPoint('TOPLEFT',182,-5); settingsButton:SetText('Settings'); settingsButton:SetScript('OnClick',toggleConfig)
local hint=panel:CreateFontString(nil,'OVERLAY','GameFontHighlightSmall'); hint:SetPoint('BOTTOMLEFT',12,12); hint:SetWidth(276); hint:SetText('Direction is a preference, not a restriction.'); hint:SetJustifyH('LEFT')
local collapsed=false
local collapse=button('-',264,-5,24,function() collapsed=not collapsed; refresh() end)
local classic={}
for i,b in ipairs(buttons) do local _,_,_,x,y=b:GetPoint(); classic[i]={x,y,b:GetWidth()} end
local disk=panel:CreateTexture(nil,'BACKGROUND'); disk:SetAllPoints(); disk:SetTexture('Interface\\AddOns\\IQN\\WheelFill')
local rim=panel:CreateTexture(nil,'BORDER'); rim:SetAllPoints(); rim:SetTexture('Interface\\AddOns\\IQN\\WheelRim')
-- Radial hit testing uses the actual compass angle, not rectangular direction buttons.
local wheel=CreateFrame('Button',nil,panel)
wheel:SetSize(290,290); wheel:SetPoint('TOP',panel,'TOP',0,-64)
local wheelBG=wheel:CreateTexture(nil,'BACKGROUND'); wheelBG:SetAllPoints(); wheelBG:SetTexture('Interface\\AddOns\\IQN\\WheelFill')
local wheelFace=wheel:CreateTexture(nil,'ARTWORK'); wheelFace:SetSize(386.6667,386.6667); wheelFace:SetPoint('CENTER',wheel,'CENTER'); wheelFace:SetTexture('Interface\\AddOns\\IQN\\CompassFace')
local wheelActive=wheel:CreateTexture(nil,'OVERLAY'); wheelActive:SetAllPoints()
local wheelModes={'N','NE','E','SE','S','SW','W','NW','Auto'}
local function wheelChoice(self)
    local x,y=GetCursorPosition(); local scale=self:GetEffectiveScale()
    local cx,cy=self:GetCenter(); if not cx then return end
    x=x/scale-cx; y=y/scale-cy
    local r=math.sqrt(x*x+y*y)/(self:GetWidth()/2)
    if r<=0.30 then return 9 end
    if r>0.97 or r<0.30 then return end
    local angle=math.deg(math.atan2 and math.atan2(x,y) or math.atan(x,y))
    return math.floor((angle+22.5+360)%360/45)+1
end
wheel:SetScript('OnClick',function(self) local i=wheelChoice(self); if i then selectMode(wheelModes[i]) end end)
wheel:Hide()
local function place(b,x,y,w,h)
    b:ClearAllPoints(); b:SetPoint('TOPLEFT',panel,'TOPLEFT',x,y); b:SetSize(w,h or 24)
end
local combatHidden,restorePanel,restoreConfig=false,false,false
local function combatVisibility()
    local hide=(IQNSettings or {}).hideCombat~=false and UnitAffectingCombat('player')
    if hide then
        if not combatHidden then restorePanel=panel:IsShown(); restoreConfig=config:IsShown(); combatHidden=true end
        panel:Hide(); config:Hide()
    elseif combatHidden then
        combatHidden=false; panel:SetShown(restorePanel); config:SetShown(restoreConfig)
    end
end
local combatFrame=CreateFrame('Frame'); combatFrame:RegisterEvent('PLAYER_REGEN_DISABLED'); combatFrame:RegisterEvent('PLAYER_REGEN_ENABLED')
combatFrame:SetScript('OnEvent',function(_,event)
    if event=='PLAYER_REGEN_DISABLED' and (IQNSettings or {}).hideCombat~=false then
        if not combatHidden then restorePanel=panel:IsShown(); restoreConfig=config:IsShown(); combatHidden=true end
        panel:Hide(); config:Hide()
    elseif event=='PLAYER_REGEN_ENABLED' and combatHidden then combatHidden=false; panel:SetShown(restorePanel); config:SetShown(restoreConfig) end
end)
panel:HookScript('OnShow',function(self) if combatHidden then self:Hide() end end)
config:HookScript('OnShow',function(self) if combatHidden then self:Hide() end end)
local function goldButton(b, texture, show)
    if not b.iqnGold then
        b.iqnGold=b:CreateTexture(nil,'ARTWORK'); b.iqnGold:SetAllPoints(); b.iqnGold:SetTexture('Interface\\AddOns\\IQN\\'..texture)
        local fs=b:GetFontString(); if fs then fs:SetDrawLayer('OVERLAY') end
    end
    b.iqnGold:SetShown(show)
    for _,tex in ipairs({b:GetNormalTexture(),b:GetPushedTexture(),b:GetHighlightTexture()}) do if tex then tex:SetAlpha(show and 0 or 1) end end
end
local function layout()
    local prefs=IQNSettings or {}; local style=prefs.menuStyle or 'Radial'; local radial=style=='Radial' and not collapsed
    local t=themes[prefs.theme] or themes.Slate
    local opacity=math.max(0.25,math.min(1,tonumber(prefs.backgroundOpacity) or 0.95))
    disk:Hide(); rim:Hide(); wheel:SetShown(radial); heading:SetShown(not radial)
    wheelBG:SetVertexColor(t[1],t[2],t[3],opacity)
    wheelFace:SetAlpha(opacity)
    wheelFace:SetVertexColor(0.85+t[1]*0.6,0.85+t[2]*0.6,0.85+t[3]*0.6)
    wheelActive:Hide()
    for i,n in ipairs(wheelModes) do if mode==n then wheelActive:SetTexture('Interface\\AddOns\\IQN\\CompassActive'..i); wheelActive:Show() end end
    panelStrip:SetShown(not radial and not collapsed)
    if panel.SetBackdropColor and radial then panel:SetBackdropColor(0,0,0,0); panel:SetBackdropBorderColor(0,0,0,0) end
    panel:SetScale(style=='Radial' and math.max(0.7,math.min(1.4,tonumber(prefs.wheelScale) or 1)) or 1)
    for i,b in ipairs(buttons) do local c=classic[i]; place(b,c[1],c[2],c[3]); b:SetShown(not collapsed or b==collapse) end
    heading:ClearAllPoints(); heading:SetPoint('TOPLEFT',12,-9); heading:SetText('IQN Navigation')
    status:ClearAllPoints(); status:SetPoint('TOPLEFT',12,-39); status:SetWidth(276); status:SetJustifyH('LEFT'); status:SetShown(not collapsed)
    hint:SetShown(not collapsed and style=='Classic'); place(settingsButton,182,-5,76)
    panel:SetSize(300,collapsed and 34 or 230); collapse:SetText(collapsed and '+' or '-')
    if radial then
        panel:SetSize(340,484); heading:ClearAllPoints(); heading:SetPoint('TOP',panel,'TOP',0,-9); heading:SetText('IQN Compass')
        for i=1,9 do buttons[i]:Hide() end
        place(buttons[10],24,-372,92); place(buttons[11],120,-372,100); place(buttons[12],224,-372,92)
        place(buttons[13],24,-401,100); place(buttons[14],128,-401,80); place(buttons[15],212,-401,104)
        place(settingsButton,122,-431,96); place(collapse,306,-12,26,26)
        status:ClearAllPoints(); status:SetPoint('TOP',panel,'TOP',0,-456); status:SetWidth(320); status:SetJustifyH('CENTER')
    elseif style=='Compact' and not collapsed then
        panel:SetSize(300,166); status:SetWidth(276)
        for i=1,9 do place(buttons[i],12+(i-1)*30,-75,29) end
        place(buttons[10],12,-102,65); place(buttons[11],80,-102,95); place(buttons[12],178,-102,110)
        place(buttons[13],12,-130,100); place(buttons[14],116,-130,80); place(buttons[15],200,-130,88)
    end
    for i=10,15 do goldButton(buttons[i],'UtilityGold',radial) end
    goldButton(settingsButton,'UtilityGold',radial)
    goldButton(collapse,'CollapseGold',style=='Radial')
    local names={'NW','N','NE','W','Auto','E','SW','S','SE','Forward'}
    for i,n in ipairs(names) do local fs=buttons[i]:GetFontString(); if fs then if mode==n then fs:SetTextColor(1,0.82,0.25) else fs:SetTextColor(0.85,0.85,0.85) end end end
    styleButton:SetText('Menu: '..style); combatButton:SetText('Hide in combat: '..(prefs.hideCombat==false and 'OFF' or 'ON'))
    scaleLabel:SetText(string.format('Wheel size: %d%%',math.floor((prefs.wheelScale or 1)*100+0.5)))
end
local function refreshImpl()
    local p=lastReport and lastReport[1]
    status:SetText('Mode: '..mode..(locked and ' | Locked' or '')..'\n'..(enabled and (p and (lastKey==key(p) and p.title or 'Destination pending: '..p.title) or 'No destination') or 'Stopped'))
    lockButton:SetText(locked and 'Unlock' or 'Lock target')
    feedbackButton:SetText('Feedback: '..(feedbackReady and IQNFeedback.enabled and 'ON' or 'OFF'))
    chatButton:SetText('Chat: '..notificationMode:sub(1,1):upper()..notificationMode:sub(2))
    local prefs=IQNSettings or {}
    themeButton:SetText(themes[prefs.theme] and prefs.theme or 'Slate')
    opacityLabel:SetText(string.format('Background opacity: %d%%',math.floor(math.max(0.25,math.min(1,tonumber(prefs.backgroundOpacity) or 0.95))*100+0.5)))
    resumeButton:SetText('Resume on login: '..(prefs.resumeLogin==false and 'OFF' or 'ON'))
    zoneButton:SetText('Zone: '..(zoneNames[prefs.zoneMode] or 'Unrestricted'))
    local info=prefs.selectedZone and C_Map.GetMapInfo and C_Map.GetMapInfo(prefs.selectedZone)
    selectedButton:SetText(info and ('Selected: '..info.name..' (change)') or 'Set selected zone to here')
    appearance(); layout(); combatVisibility()
end
refresh=function() pcall(refreshImpl) end
refresh()
