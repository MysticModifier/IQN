local frame = CreateFrame('Frame')
local waypoint, lastKey, enabled
local lastReport, lastMissing, lastUnresolved
local retryPending=false
local mode, locked, skipped = 'Auto', nil, {}
local panel, refresh
local feedbackReady, previousQuests, questStarts = false, {}, {}
local function log(event, data)
    if not feedbackReady or not IQNFeedback.enabled then return end
    local entries=IQNFeedback.entries
    entries[#entries+1]={time=time(),version='0.4.1-alpha',event=event,data=data or {}}
    while #entries>IQNFeedback.limit do table.remove(entries,1) end
end
local function feedbackInit()
    IQNFeedback=IQNFeedback or {}
    local f=IQNFeedback
    if f.enabled==nil then f.enabled=true end
    f.entries=f.entries or {}; f.limit=f.limit or 2000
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
local function key(p) return string.format('%d:%.5f:%.5f:%s',p.map,p.x,p.y,p.title) end
local function say(s) print('|cff55ddffIQN:|r '..s) end
local function clear()
    if waypoint then TomTom:RemoveWaypoint(waypoint) end
    waypoint, lastKey = nil, nil
end
local function scan()
    local db = QuestieLoader:ImportModule('QuestieDB')
    local zones = QuestieLoader:ImportModule('ZoneDB')
    local map = C_Map.GetBestMapForUnit('player')
    local pos = map and C_Map.GetPlayerMapPosition(map,'player')
    if not pos then return nil, 'Player position unavailable.' end
    local candidates, missing, unresolved = {}, 0, {}
    local dir=directions[mode]
    if mode=='Forward' and GetPlayerFacing then
        local f=GetPlayerFacing()
        if f then dir={-math.sin(f),-math.cos(f)} end
    end
    local questID
    local function addSpawns(spawns,title)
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
                        local aligned=false
                        if dir and m==map and d>0 then
                            aligned=((x-ref.x)*dir[1]+(y-ref.y)*dir[2])/math.sqrt(d*(dir[1]^2+dir[2]^2)) >= 0.3826834324
                        end
                        candidates[#candidates+1]={map=m,x=x,y=y,title=title,questID=questID,d=d,localMap=m==map,aligned=aligned}
                    end
                end
            end
        end
    end
    local function add(kind,id,title)
        local query = kind == 'NPC' and db.QueryNPC or db.QueryObject
        if type(query) ~= 'function' then return end
        local ok,r = pcall(query,id,{'name','spawns'})
        if ok and type(r)=='table' then addSpawns(r[2],title..' - '..tostring(r[1] or id)) end
    end
    for i=1,C_QuestLog.GetNumQuestLogEntries() do
        local info=C_QuestLog.GetInfo(i)
        if info and not info.isHeader and info.questID and info.questID>0 then
            questID=info.questID
            local before=#candidates
            local q=db.GetQuest(info.questID)
            local objectiveDetails={}
            local complete=info.isComplete==true or info.isComplete==1
            if C_QuestLog.ReadyForTurnIn then
                local ok,r=pcall(C_QuestLog.ReadyForTurnIn,info.questID)
                if ok then complete=complete or r==true or r==1 end
            end
            if q and complete and type(q.Finisher)=='table' then
                for _,kind in ipairs({'NPC','Object'}) do
                    for _,id in ipairs(type(q.Finisher[kind])=='table' and q.Finisher[kind] or {}) do
                        if type(id)=='number' then add(kind,id,info.title..' (turn in)') end
                    end
                end
            elseif q then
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
                                local query=kind=='NPC' and db.QueryNPC or db.QueryObject
                                if type(query)=='function' then
                                    local good,r=pcall(query,id,{'name','spawns'})
                                    if good and type(r)=='table' and type(r[1])=='string' then
                                        for _,o in ipairs(live) do
                                            if not o.finished and type(o.text)=='string' and o.text:lower():find(r[1]:lower(),1,true) then
                                                addSpawns(r[2],info.title..' - '..o.text); break
                                            end
                                        end
                                    end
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
                    if not finished then addSpawns(trigger[2],info.title..' - '..tostring(trigger[1] or 'Explore')) end
                end
                for j,obj in ipairs(type(q.objectives)=='table' and q.objectives or {}) do
                    local progress=ok and type(live)=='table' and live[j]
                    if type(obj)=='table' and type(progress)=='table' and progress.finished==false then
                        addSpawns(obj.spawnList,info.title..' - '..tostring(progress.text or 'Objective'))
                    end
                end
            end
            if #candidates==before then missing=missing+1; unresolved[#unresolved+1]={questID=info.questID,title=info.title,objectives=objectiveDetails,complete=complete} end
        end
    end
    local available={}
    for _,c in ipairs(candidates) do available[key(c)]=true end
    if locked and not available[locked] then locked=nil end
    for k in pairs(skipped) do if not available[k] then skipped[k]=nil end end
    table.sort(candidates,function(a,b)
        if locked and (key(a)==locked)~=(key(b)==locked) then return key(a)==locked end
        if (not skipped[key(a)])~=(not skipped[key(b)]) then return not skipped[key(a)] end
        if a.aligned~=b.aligned then return a.aligned end
        if a.localMap~=b.localMap then return a.localMap end
        if a.map==b.map and a.d~=b.d then return a.d<b.d end
        if a.map~=b.map then return a.map<b.map end
        if a.title~=b.title then return a.title<b.title end
        if a.x~=b.x then return a.x<b.x end
        return a.y<b.y
    end)
    return candidates,missing,unresolved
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
    elseif r and skipped[key(r)] and not skipped[key(p)] then reason='Skipped alternative'
    elseif r and p.aligned~=r.aligned then reason='Directional preference: '..mode
    elseif not r then reason='Only supported destination'
    elseif p.localMap ~= r.localMap then reason='Current-zone preference'
    elseif p.map ~= r.map then reason='Map ID fallback (not a travel-distance comparison)'
    elseif p.d < r.d then reason='Nearest estimated destination on this map'
    else reason='Equal or unknown distance; deterministic title/coordinate tie-break' end
    return reason
end
local function describe(p)
    if not p then return nil end
    return {questID=p.questID,title=p.title,map=p.map,x=p.x,y=p.y,distance=distance(p),aligned=p.aligned,localMap=p.localMap}
end
local function reportUnresolved()
    for _,q in ipairs(lastUnresolved or {}) do
        say('Unresolved: '..q.questID..' '..q.title..(q.complete and ' (turn in)' or ''))
        for _,o in ipairs(q.objectives) do say('  '..tostring(o.type or 'unknown')..': '..tostring(o.text or '?')) end
    end
end
local function explain(list, missing, detailed)
    local p,r=list[1],list[2]
    if not p then say('No supported destinations; unresolved quests: '..missing); if detailed then reportUnresolved() end; return end
    local reason=reasonFor(list)
    say('Mode: '..mode..' | Selected: '..p.title..' | '..reason..' | Distance: '..distance(p))
    if r then say('Next ranked: '..r.title..' | Distance: '..distance(r)) end
    if detailed then
        for i,c in ipairs(list) do
            say(string.format('#%d %s | Map %d | %s | %s',i,c.title,c.map,(c.localMap and 'current zone' or 'other zone')..(c.aligned and ', aligned' or '')..(skipped[key(c)] and ', skipped' or ''),distance(c)))
        end
        reportUnresolved(); say('Unresolved quests: '..missing..'. Rewards and travel time are not scored.')
    end
end
local lastIssue
local function update(verbose)
    local ok,list,missing,unresolved=pcall(scan)
    if not ok then log('scan_error',{message=tostring(list)}); lastReport=nil; if refresh then refresh() end; say('Scan error: '..tostring(list)); return end
    if not list then lastReport=nil; if refresh then refresh() end; if verbose then say(missing) end; return end
    local issue=tostring(missing)..':'..tostring(#list==0)
    for _,q in ipairs(unresolved) do issue=issue..':'..q.questID end
    if issue~=lastIssue then
        log('scan_status',{candidates=#list,unresolved=missing,quests=unresolved}); lastIssue=issue
    end
    lastReport,lastMissing,lastUnresolved=list,missing,unresolved
    if refresh then refresh() end
    local p=list[1]
    if not p then clear(); if verbose then say('No supported destinations. Unresolved quests: '..missing); reportUnresolved() end; return end
    local key=key(p)
    if key~=lastKey then
        clear()
        waypoint=TomTom:AddWaypoint(p.map,p.x,p.y,{title='IQN: '..p.title,persistent=false,cleardistance=0})
        if waypoint then TomTom:SetCrazyArrow(waypoint,10,p.title); lastKey=key; log('recommendation',{mode=mode,selected=describe(p),alternative=describe(list[2]),reason=reasonFor(list),candidates=#list,unresolved=missing}); explain(list,missing,false) end
    end
    if verbose then say('Candidate locations: '..#list..'; unresolved quests: '..missing) end
end
SLASH_IQN1='/iqn'
SlashCmdList.IQN=function(msg)
    local raw=msg:match('^%s*(.-)%s*$')
    msg=msg:lower():match('^%s*(.-)%s*$')
    if msg=='feedback on' then
        IQNFeedback.enabled=true; previousQuests=questSnapshot(); questStarts={}; lastIssue=nil
        log('feedback_enabled',{mode=mode,selected=describe(lastReport and lastReport[1])}); say('Feedback enabled.'); if refresh then refresh() end
    elseif msg=='feedback off' then log('feedback_disabled'); IQNFeedback.enabled=false; say('Feedback disabled.'); if refresh then refresh() end
    elseif msg=='feedback' then say('Feedback '..(IQNFeedback.enabled and 'ON' or 'OFF')..'; '..#IQNFeedback.entries..' entries. /iqn feedback on|off; /iqn rate good|bad; /iqn note TEXT; /iqn feedback clear confirm')
    elseif msg=='feedback clear confirm' then IQNFeedback.entries={}; say('Feedback log cleared.')
    elseif msg=='rate good' or msg=='rate bad' then
        if IQNFeedback.enabled then log('rating',{rating=msg:sub(6),selected=describe(lastReport and lastReport[1])}); say('Rating recorded.') else say('Enable feedback first.') end
    elseif msg:sub(1,5)=='note ' then
        if IQNFeedback.enabled then log('note',{text=raw:sub(6,505),selected=describe(lastReport and lastReport[1])}); say('Note recorded.') else say('Enable feedback first.') end
    elseif msg=='stop' then log('navigation_stop'); enabled=false; locked=nil; skipped={}; clear(); lastReport=nil; if refresh then refresh() end; say('Stopped.')
    elseif msg=='start' or msg=='scan' or msg=='' then enabled=true; update(true)
    elseif msg=='panel' then if panel:IsShown() then panel:Hide() else panel:Show() end
    elseif msg=='why' then
        if lastReport then explain(lastReport,lastMissing,true) else say('No recent scan. Type /iqn start.') end
    else say('/iqn start | /iqn scan | /iqn stop | /iqn why | /iqn panel | /iqn feedback') end
end
frame:RegisterEvent('PLAYER_LOGIN')
frame:RegisterEvent('QUEST_LOG_UPDATE')
frame:RegisterEvent('QUEST_TURNED_IN')
frame:RegisterEvent('PLAYER_LOGOUT')
frame:RegisterEvent('ZONE_CHANGED_NEW_AREA')
frame:SetScript('OnEvent',function(_,event,questID)
    if event=='PLAYER_LOGIN' then feedbackInit(); if IQNFeedback.enabled then previousQuests=questSnapshot() end; IQNSettings=IQNSettings or {}; mode=IQNSettings.mode or 'Auto'; if mode~='Auto' and mode~='Forward' and not directions[mode] then mode='Auto' end; if IQNSettings.point then panel:ClearAllPoints(); panel:SetPoint(IQNSettings.point,UIParent,IQNSettings.point,IQNSettings.x or 0,IQNSettings.y or 0) end; if IQNSettings.hidden then panel:Hide() end; refresh(); say('0.4.1 Alpha loaded. Type /iqn start.')
    elseif event=='PLAYER_LOGOUT' then log('session_end')
    elseif event=='QUEST_TURNED_IN' then
        log('quest_turned_in',{questID=questID,elapsed=questStarts[questID] and time()-questStarts[questID] or nil})
        if enabled and not retryPending and C_Timer and C_Timer.After then
            retryPending=true
            C_Timer.After(1,function() retryPending=false; if enabled then log('navigation_recovery',{trigger='quest_turn_in'}); update(false) end end)
        end
    else if event=='QUEST_LOG_UPDATE' then trackQuests() end; if enabled then update(false) end end
end)

-- Independent navigation controls; no protected gameplay actions.
panel=CreateFrame('Frame','IQNNavigationPanel',UIParent,'BackdropTemplate')
panel:SetSize(300,273)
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
status:SetPoint('TOPLEFT',12,-33); status:SetWidth(276); status:SetJustifyH('LEFT')
local buttons={}
local function button(label,x,y,w,fn)
    local b=CreateFrame('Button',nil,panel,'UIPanelButtonTemplate')
    b:SetSize(w,24); b:SetPoint('TOPLEFT',x,y); b:SetText(label); b:SetScript('OnClick',fn); buttons[#buttons+1]=b; return b
end
local function selectMode(m)
    local before=describe(lastReport and lastReport[1]); local oldMode=mode
    mode=m; IQNSettings=IQNSettings or {}; IQNSettings.mode=m; locked=nil; skipped={}; enabled=true; update(true)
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
    for _,c in ipairs(lastReport) do if c.questID==id then skipped[key(c)]=true end end
    local any=false; for _,c in ipairs(lastReport) do if not skipped[key(c)] then any=true end end
    if not any then skipped={} end
    update(true)
    log('skip',{before=before,after=describe(lastReport and lastReport[1])})
end)
local lockButton=button('Lock target',190,-130,98,function()
    if locked then locked=nil elseif lastReport and lastReport[1] then locked=key(lastReport[1]) end
    log('lock_change',{locked=locked~=nil,selected=describe(lastReport and lastReport[1])})
    if enabled then update(true) else refresh() end
end)
button('Start / Scan',12,-166,100,function() enabled=true; update(true) end)
button('Why?',116,-166,80,function() if lastReport then explain(lastReport,lastMissing,true) end end)
button('Stop',200,-166,88,function() SlashCmdList.IQN('stop') end)
local feedbackButton=button('Feedback',12,-195,276,function() if feedbackReady then SlashCmdList.IQN(IQNFeedback.enabled and 'feedback off' or 'feedback on') end end)
local hint=panel:CreateFontString(nil,'OVERLAY','GameFontHighlightSmall'); hint:SetPoint('BOTTOMLEFT',12,12); hint:SetWidth(276); hint:SetText('Direction is a preference, not a restriction.'); hint:SetJustifyH('LEFT')
local collapsed=false
local collapse=button('-',264,-5,24,function(self)
    collapsed=not collapsed
    for _,b in ipairs(buttons) do if b~=self then b:SetShown(not collapsed) end end
    status:SetShown(not collapsed); hint:SetShown(not collapsed); panel:SetHeight(collapsed and 34 or 273); self:SetText(collapsed and '+' or '-')
end)
refresh=function()
    local p=lastReport and lastReport[1]
    status:SetText('Mode: '..mode..(locked and ' | Locked' or '')..'\n'..(enabled and (p and p.title or 'No destination') or 'Stopped'))
    lockButton:SetText(locked and 'Unlock' or 'Lock target')
    feedbackButton:SetText('Feedback: '..(feedbackReady and IQNFeedback.enabled and 'ON' or 'OFF'))
end
refresh()
