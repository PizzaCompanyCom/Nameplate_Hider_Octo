-- TPNH 1.5.4. Legacy WoW 1.12 / OctoWoW 1.17; Lua 5.0-compatible.
local addon=CreateFrame('Frame')
local totemNames={'Searing Totem','Magma Totem','Fire Nova Totem','Stoneclaw Totem','Stoneskin Totem','Earthbind Totem','Strength of Earth Totem','Tremor Totem','Healing Stream Totem','Mana Spring Totem','Mana Tide Totem','Poison Cleansing Totem','Disease Cleansing Totem','Fire Resistance Totem','Frost Resistance Totem','Nature Resistance Totem','Grounding Totem','Windfury Totem','Grace of Air Totem','Windwall Totem','Sentry Totem','Flametongue Totem','Tranquil Air Totem'}
local knownTotems,learned,hidden={},{},{}
local debugMode=false
local npcNames, playerNames, nonpvpNames = {}, {}, {}
local settingsWindow, management, commandsWindow, refreshNames, placeLauncher
local function initDB()
 TPNH_DB=TPNH_DB or {}
 TPNH_DB.include=TPNH_DB.include or {}
 TPNH_DB.exclude=TPNH_DB.exclude or {}
 if type(TPNH_DB.iconAngle)~="number" then TPNH_DB.iconAngle=225 end
end
local lastStats={plates=0,matches=0,hidden=0}
local function norm(s)
 if type(s)~='string' then return nil end
 return string.lower(string.gsub(s,'^%s*(.-)%s*$','%1'))
end
for _,v in ipairs(totemNames) do knownTotems[norm(v)]=true end
local function msg(s) if DEFAULT_CHAT_FRAME then DEFAULT_CHAT_FRAME:AddMessage('|cff66ccffTPNH|r '..s) end end
local function isTotem(n)
 if not n then return false end
 if knownTotems[n] or string.find(n,'totem',1,true) then return true end
 return false
end
local function safeExists(u)
 local ok, exists=pcall(UnitExists,u)
 return ok and exists
end
local function classifyUnit(u)
 if not safeExists(u) then return end
 local n=norm(UnitName(u))
 if not n then return end
 if UnitIsPlayer(u) then
  playerNames[n]=true; npcNames[n]=nil
  if UnitIsPVP and UnitIsEnemy and UnitIsEnemy('player',u) and not UnitIsPVP(u) then nonpvpNames[n]=true else nonpvpNames[n]=nil end
 elseif not (UnitPlayerControlled and UnitPlayerControlled(u)) and not isTotem(n) then
  npcNames[n]=true
 end
end
local function learnUnit(u)
 if not safeExists(u) or UnitIsPlayer(u) then return end
 local n=norm(UnitName(u))
 if n and n~='' and not isTotem(n) then learned[n]=true end
end
local function scanUnits()
 for _,u in ipairs({'target','mouseover','targettarget','pettarget'}) do classifyUnit(u) end
 for i=1,4 do classifyUnit('party'..i) end
 for i=1,40 do classifyUnit('raid'..i) end
 learnUnit('pet')
 for i=1,4 do learnUnit('partypet'..i) end
 for i=1,40 do learnUnit('raidpet'..i) end
 for _,u in ipairs({'target','mouseover','targettarget','pettarget'}) do
  if safeExists(u) and UnitPlayerControlled and UnitPlayerControlled(u) and not UnitIsPlayer(u) then learnUnit(u) end
 end
end
local function shouldHide(n)
 n=norm(n)
 if not n then return false end
 if TPNH_DB and TPNH_DB.exclude and TPNH_DB.exclude[n] then return false end
 local db=TPNH_DB or {}
 if db.totems~=false and isTotem(n) then return true end
 if db.include and db.include[n] then return true end
 if db.pets~=false and learned[n] then return true end
 if db.nonpvp and nonpvpNames[n] then return true end
 if db.npcs and npcNames[n] and not playerNames[n] then return true end
 return false
end
-- Native 1.12 nameplates normally live directly under WorldFrame. Do not
-- scan/hide UIParent windows: they may contain the same text as nameplates.
local lastSamples={}
local function collectText(f,depth,out)
 if depth>7 then return end
 if f.GetRegions then
  local r={f:GetRegions()}
  for _,v in ipairs(r) do
   if v.GetObjectType and v:GetObjectType()=='FontString' and v.GetText then
    local s=v:GetText()
    if s and s~='' then table.insert(out,s) end
   end
  end
 end
 if f.GetChildren then
  local c={f:GetChildren()}
  for _,v in ipairs(c) do collectText(v,depth+1,out) end
 end
end
local function hasBar(f,depth)
 if depth>7 then return false end
 if f.GetObjectType and f:GetObjectType()=='StatusBar' then return true end
 if f.GetChildren then
  local c={f:GetChildren()}
  for _,v in ipairs(c) do if hasBar(v,depth+1) then return true end end
 end
 return false
end
-- Track modifications per plate. Never restore unrelated active nameplates.
-- Do not change StatusBar alpha or its value: the legacy client owns health updates.
local muted={}
local plateObjects={}
local function muteObject(o, owned)
 if not o or not o.SetAlpha or not o.GetAlpha then return end
 if not owned[o] then
  local a=o:GetAlpha()
  -- Only capture a nonzero baseline; 0 may be a value left by an earlier scan.
  owned[o]=a
 end
 o:SetAlpha(0)
end
local function muteTree(f,depth,owned)
 if depth>7 then return end
 -- Hide parent for client builds that honor it; suppress visual regions as fallback.
 -- Never write alpha directly to StatusBar objects.
 if depth==0 then muteObject(f,owned) end
 if f.GetRegions then
  local r={f:GetRegions()}
  for _,v in ipairs(r) do muteObject(v,owned) end
 end
 if f.GetChildren then
  local c={f:GetChildren()}
  for _,v in ipairs(c) do muteTree(v,depth+1,owned) end
 end
end
local function restorePlate(f)
 local owned=plateObjects[f]
 if not owned then return end
 for obj,alpha in pairs(owned) do
  if obj and obj.SetAlpha then obj:SetAlpha(alpha) end
 end
 plateObjects[f]=nil
 hidden[f]=nil
end
local function restoreHidden()
 for f in pairs(plateObjects) do restorePlate(f) end
 lastStats={plates=0,matches=0,hidden=0}
end
local function scan()
 if TPNH_DB and TPNH_DB.enabled==false then restoreHidden(); return end
 scanUnits()
 local stats={plates=0,matches=0,hidden=0}
 local samples={}
 local current={}
 if WorldFrame and WorldFrame.GetChildren then
  local children={WorldFrame:GetChildren()}
  for _,f in ipairs(children) do
   local w=f.GetWidth and (f:GetWidth() or 0) or 0
   local h=f.GetHeight and (f:GetHeight() or 0) or 0
   if w>=25 and w<=550 and h>=4 and h<=240 and hasBar(f,0) then
    local strings={}
    collectText(f,0,strings)
    if table.getn(strings)>0 then
     stats.plates=stats.plates+1
     -- Only the first detected label is used as the plate's name.
     -- Other labels (level, status, etc.) must not cause a match.
     local name=strings[1]
     local match=shouldHide(name)
     if table.getn(samples)<8 then
      table.insert(samples,name..(match and ' [MATCH]' or ''))
     end
     if match then
      stats.matches=stats.matches+1
      current[f]=true
      hidden[f]=true
      if not plateObjects[f] then plateObjects[f]={} end
      muteTree(f,0,plateObjects[f])
     end
    end
   end
  end
 end
 -- Restore only plates that are no longer selected, never all matches.
 for f in pairs(plateObjects) do
  if not current[f] then restorePlate(f) end
 end
 for _ in pairs(hidden) do stats.hidden=stats.hidden+1 end
 lastStats=stats
 lastSamples=samples
end
-- Diagnostic snapshot: examine actual alpha/visibility of nameplate components.
local function stateOf(o)
 if not o then return 'missing' end
 local a=o.GetAlpha and o:GetAlpha() or -1
 local shown=o.IsShown and o:IsShown() or false
 local visible=o.IsVisible and o:IsVisible() or false
 return 'alpha='..string.format('%.2f',a)..' shown='..(shown and 'Y' or 'N')..' visible='..(visible and 'Y' or 'N')
end
local function diagnosePlate(f)
 msg('FRAME '..stateOf(f))
 local bar=nil
 local label=nil
 local function walk(obj,d)
  if d>7 then return end
  if obj.GetObjectType and obj:GetObjectType()=='StatusBar' and not bar then bar=obj end
  if obj.GetRegions then
   local r={obj:GetRegions()}
   for _,v in ipairs(r) do
    if v.GetObjectType and v:GetObjectType()=='FontString' and v.GetText and v:GetText() and v:GetText()~='' and not label then label=v end
   end
  end
  if obj.GetChildren then
   local c={obj:GetChildren()}
   for _,v in ipairs(c) do walk(v,d+1) end
  end
 end
 walk(f,0)
 msg('BAR '..stateOf(bar)..' | TEXT '..stateOf(label))
end
local function diagnoseMatches()
 local count=0
 if WorldFrame and WorldFrame.GetChildren then
  local children={WorldFrame:GetChildren()}
  for _,f in ipairs(children) do
   local w=f.GetWidth and (f:GetWidth() or 0) or 0
   local h=f.GetHeight and (f:GetHeight() or 0) or 0
   if w>=25 and w<=550 and h>=4 and h<=240 and hasBar(f,0) then
    local names={}; collectText(f,0,names)
    if table.getn(names)>0 and shouldHide(names[1]) then
     count=count+1
     msg('DIAG '..count..': '..names[1])
     diagnosePlate(f)
     if count>=3 then break end
    end
   end
  end
 end
 if count==0 then msg('No matching frames to diagnose.') end
end
local elapsed=0
addon:SetScript('OnUpdate',function()
 elapsed=elapsed+(arg1 or 0)
 if elapsed<0.03 then return end
 elapsed=0
 scan()
end)
addon:RegisterEvent('VARIABLES_LOADED')
addon:RegisterEvent('PLAYER_ENTERING_WORLD')
addon:RegisterEvent('UNIT_PET')
addon:RegisterEvent('RAID_ROSTER_UPDATE')
addon:RegisterEvent('PARTY_MEMBERS_CHANGED')
addon:SetScript('OnEvent',function()
 if event=='VARIABLES_LOADED' or event=='PLAYER_ENTERING_WORLD' then
  initDB()
  if placeLauncher then placeLauncher() end
 end
 scanUnits()
end)
SLASH_TPNH1='/tpnh'
SlashCmdList['TPNH']=function(input)
 local _,_,cmd,rest=string.find(input or '','^%s*(%S+)%s*(.-)%s*$')
 rest=rest or ''
 cmd=norm(cmd or '')
 TPNH_DB=TPNH_DB or {}
 TPNH_DB.include=TPNH_DB.include or {}
 TPNH_DB.exclude=TPNH_DB.exclude or {}
 if cmd=='add' or cmd=='remove' or cmd=='exclude' then
  local name=rest~='' and rest or (safeExists('target') and UnitName('target'))
  local n=norm(name)
  if not n or n=='' then msg('Select a target or enter a name.'); return end
  if cmd=='add' then TPNH_DB.include[n]=true; TPNH_DB.exclude[n]=nil
  elseif cmd=='exclude' then TPNH_DB.exclude[n]=true; TPNH_DB.include[n]=nil
  else TPNH_DB.include[n]=nil; TPNH_DB.exclude[n]=nil; learned[n]=nil end
  msg(cmd..': '..name)
 elseif cmd=='learn' then
  if safeExists('target') and not UnitIsPlayer('target') then
   local n=norm(UnitName('target'))
   if n then TPNH_DB.include[n]=true; TPNH_DB.exclude[n]=nil; msg('Learned: '..UnitName('target')) end
  else msg('Target a pet or totem first.') end
 elseif cmd=='list' then
  for _,key in ipairs({'include','exclude'}) do
   msg(key..':')
   local names={}
   for n in pairs(TPNH_DB[key]) do table.insert(names,n) end
   table.sort(names)
   if table.getn(names)==0 then msg('(empty)') end
   for _,n in ipairs(names) do msg(n) end
  end
 elseif cmd=='manage' then
  if management then management:Show() end
 elseif cmd=='help' or cmd=='commands' then
  if commandsWindow then commandsWindow:Show() end
 elseif cmd=='enable' or cmd=='disable' then
  TPNH_DB.enabled=(cmd=='enable')
  if not TPNH_DB.enabled then restoreHidden() end
  msg('Filtering '..(TPNH_DB.enabled and 'ON' or 'OFF'))
 elseif cmd=='debug' then
  debugMode=not debugMode
  msg('Debug '..(debugMode and 'ON' or 'OFF')..'. Use /tpnh inspect while nameplates are visible.')
 elseif cmd=='inspect' then
  msg('WorldFrame plates: '..lastStats.plates..' | matches: '..lastStats.matches..' | hidden: '..lastStats.hidden)
  if debugMode then for _,s in ipairs(lastSamples) do msg('Plate: '..s) end end
  if debugMode then msg('MATCH means selected for suppression; hidden counts attempts, not confirmed invisible plates.') end
 elseif cmd=='diagnose' then
  diagnoseMatches()
 elseif cmd=='status' then
  local count=0 for _ in pairs(learned) do count=count+1 end
  msg('v1.5.4 | enabled: '..((TPNH_DB.enabled==false) and 'OFF' or 'ON')..' | candidates: '..lastStats.plates..' | matches: '..lastStats.matches..' | hidden: '..lastStats.hidden..' | pet names: '..count)
 elseif cmd=='config' or cmd=='settings' or cmd=='' then
  if settingsWindow then if settingsWindow:IsShown() then settingsWindow:Hide() else settingsWindow:Show() end end
 elseif cmd=='npcs' or cmd=='nonpvp' or cmd=='totems' or cmd=='pets' then
  local val=norm(rest)
  if val=='on' then TPNH_DB[cmd]=true elseif val=='off' then TPNH_DB[cmd]=false else msg('Usage: /tpnh '..cmd..' on/off'); return end
  msg(cmd..' '..val)
 else
  msg('Use /tpnh help for the full command list.')
 end
 if refreshNames then refreshNames() end
end

-- Settings panel (legacy 1.12-compatible widgets, no modern Settings API).
local panel=CreateFrame('Frame','TPNHSettingsWindow',UIParent)
settingsWindow=panel
panel:SetWidth(355); panel:SetHeight(350)
panel:SetPoint('CENTER',UIParent,'CENTER',0,0)
panel:SetFrameStrata('DIALOG')
panel:SetMovable(true); panel:EnableMouse(true)
panel:RegisterForDrag('LeftButton')
panel:SetScript('OnDragStart',function() this:StartMoving() end)
panel:SetScript('OnDragStop',function() this:StopMovingOrSizing() end)
panel:SetBackdrop({bgFile='Interface\\DialogFrame\\UI-DialogBox-Background',edgeFile='Interface\\DialogFrame\\UI-DialogBox-Border',tile=true,tileSize=32,edgeSize=32,insets={left=10,right=10,top=10,bottom=10}})
local title=panel:CreateFontString(nil,'OVERLAY','GameFontNormalLarge')
title:SetPoint('TOP',panel,'TOP',0,-22); title:SetText('Nameplate Hider')
local close=CreateFrame('Button',nil,panel,'UIPanelCloseButton')
close:SetPoint('TOPRIGHT',panel,'TOPRIGHT',-5,-5)
local function checkbox(key,label,y)
 local b=CreateFrame('CheckButton',nil,panel,'UICheckButtonTemplate')
 b:SetPoint('TOPLEFT',panel,'TOPLEFT',20,y)
 local t=panel:CreateFontString(nil,'OVERLAY','GameFontNormal')
 t:SetPoint('LEFT',b,'RIGHT',3,0); t:SetText(label)
 b:SetScript('OnClick',function() TPNH_DB[key]=this:GetChecked() and true or false end)
 b:SetScript('OnShow',function() TPNH_DB=TPNH_DB or {}; this:SetChecked(TPNH_DB[key]==true or (TPNH_DB[key]==nil and (key=='totems' or key=='pets'))) end)
 return b
end
checkbox('totems','Hide Shaman Totems',-55)
checkbox('pets','Hide Hunter / Warlock Pets',-92)
checkbox('nonpvp','Hide enemy non-PvP players (known only)',-129)
checkbox('npcs','Hide ordinary NPCs (known only)',-166)
local note=panel:CreateFontString(nil,'OVERLAY','GameFontHighlightSmall')
note:SetWidth(310); note:SetJustifyH('LEFT')
note:SetPoint('TOPLEFT',panel,'TOPLEFT',24,-214)
note:SetText('Legacy API limitation: NPC and PvP filters work only for identified names. Unknown nameplates stay visible to protect player nameplates.')
local help=CreateFrame('Button',nil,panel,'UIPanelButtonTemplate')
help:SetWidth(135); help:SetHeight(24)
help:SetPoint('BOTTOM',panel,'BOTTOM',0,48); help:SetText('Inspect Nameplates')
help:SetScript('OnClick',function() msg('Candidates: '..lastStats.plates..' | matches: '..lastStats.matches..' | hidden: '..lastStats.hidden) end)
panel:Hide()


-- Movable minimap launcher; compatible with classic 1.12 Lua/UI API.
local launcher=CreateFrame('Button','TPNHMinimapButton',Minimap)
launcher:SetWidth(32); launcher:SetHeight(32)
launcher:SetFrameStrata('MEDIUM')
launcher:SetFrameLevel(8)
launcher:RegisterForClicks('LeftButtonUp','RightButtonUp')
launcher:RegisterForDrag('LeftButton')
launcher:SetHighlightTexture('Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight')
local icon=launcher:CreateTexture(nil,'ARTWORK')
icon:SetWidth(20); icon:SetHeight(20)
icon:SetPoint('CENTER',launcher,'CENTER',0,0)
icon:SetTexture('Interface\\Icons\\Ability_Hunter_BeastCall')
local border=launcher:CreateTexture(nil,'OVERLAY')
border:SetWidth(53); border:SetHeight(53)
border:SetPoint('TOPLEFT',launcher,'TOPLEFT',0,0)
border:SetTexture('Interface\\Minimap\\MiniMap-TrackingBorder')
placeLauncher=function()
 TPNH_DB=TPNH_DB or {}
 local a=TPNH_DB.iconAngle or 225
 local radians=a*math.pi/180
 launcher:ClearAllPoints()
 launcher:SetPoint('CENTER',Minimap,'CENTER',math.cos(radians)*80,math.sin(radians)*80)
end
local function updateLauncherTooltip()
 if not GameTooltip then return end
 GameTooltip:SetOwner(launcher,'ANCHOR_LEFT')
 GameTooltip:AddLine('Totem & Pet Nameplate Hider',1,0.82,0)
 GameTooltip:AddLine('Left-click: Settings',1,1,1)
 GameTooltip:AddLine('Right-click: Filtering ON/OFF',1,1,1)
 GameTooltip:AddLine('Drag: Move icon',1,1,1)
 GameTooltip:AddLine('Filtering: '..((TPNH_DB and TPNH_DB.enabled==false) and 'OFF' or 'ON'),0.5,0.85,1)
 GameTooltip:Show()
end
launcher:SetScript('OnEnter',function() updateLauncherTooltip() end)
launcher:SetScript('OnLeave',function() GameTooltip:Hide() end)
launcher:SetScript('OnClick',function()
 TPNH_DB=TPNH_DB or {}
 if arg1=='RightButton' then
  TPNH_DB.enabled=not (TPNH_DB.enabled~=false)
  if not TPNH_DB.enabled then restoreHidden() end
  msg('Filtering '..(TPNH_DB.enabled and 'ON' or 'OFF'))
  if GameTooltip and GameTooltip:IsShown() then updateLauncherTooltip() end
 else
  if settingsWindow:IsShown() then settingsWindow:Hide() else settingsWindow:Show() end
 end
end)
local dragging=false
launcher:SetScript('OnDragStart',function() dragging=true end)
launcher:SetScript('OnDragStop',function() dragging=false; placeLauncher() end)
launcher:SetScript('OnUpdate',function()
 if not dragging then return end
 local x,y=GetCursorPosition()
 local scale=Minimap:GetEffectiveScale()
 if scale and scale>0 then x=x/scale; y=y/scale end
 local mx,my=Minimap:GetCenter()
 if not mx or not my then return end
 local dx,dy=x-mx,y-my
 local a=math.atan2 and math.atan2(dy,dx) or math.atan(dy/(dx==0 and 0.00001 or dx))
 if not math.atan2 and dx<0 then a=a+math.pi end
 if not a then return end
 TPNH_DB=TPNH_DB or {}
 TPNH_DB.iconAngle=a*180/math.pi
 placeLauncher()
end)
-- Initial placement without touching saved variables before VARIABLES_LOADED.
launcher:SetPoint('CENTER',Minimap,'CENTER',-56.57,-56.57)

-- Management and command reference use only legacy frame widgets.
local function window(name,w,h,heading)
 local f=CreateFrame('Frame',name,UIParent)
 f:SetWidth(w); f:SetHeight(h); f:SetPoint('CENTER',UIParent,'CENTER',0,0)
 f:SetFrameStrata('DIALOG'); f:SetMovable(true); f:EnableMouse(true)
 f:RegisterForDrag('LeftButton')
 f:SetScript('OnDragStart',function() this:StartMoving() end)
 f:SetScript('OnDragStop',function() this:StopMovingOrSizing() end)
 f:SetBackdrop({bgFile='Interface\\DialogFrame\\UI-DialogBox-Background',edgeFile='Interface\\DialogFrame\\UI-DialogBox-Border',tile=true,tileSize=32,edgeSize=32,insets={left=10,right=10,top=10,bottom=10}})
 local t=f:CreateFontString(nil,'OVERLAY','GameFontNormalLarge'); t:SetPoint('TOP',f,'TOP',0,-20); t:SetText(heading)
 local c=CreateFrame('Button',nil,f,'UIPanelCloseButton'); c:SetPoint('TOPRIGHT',f,'TOPRIGHT',-5,-5)
 f:Hide(); return f
end
local function button(f,label,w,x,y,fn)
 local b=CreateFrame('Button',nil,f,'UIPanelButtonTemplate'); b:SetWidth(w); b:SetHeight(24); b:SetPoint('TOPLEFT',f,'TOPLEFT',x,y); b:SetText(label); b:SetScript('OnClick',fn); return b
end
management=window('TPNHManagementWindow',440,410,'Nameplate Management')
local mode='include'
local page=1
local rows={}
local names={}
local count=management:CreateFontString(nil,'OVERLAY','GameFontHighlightSmall'); count:SetPoint('BOTTOMLEFT',management,'BOTTOMLEFT',24,50)
local entry=CreateFrame('EditBox','TPNHNameEntry',management,'InputBoxTemplate'); entry:SetWidth(380); entry:SetHeight(24); entry:SetPoint('TOPLEFT',management,'TOPLEFT',30,-80); entry:SetAutoFocus(false); entry:SetMaxLetters(120)
local function addName(target)
 initDB()
 local n=norm(target and (safeExists('target') and UnitName('target')) or (not target and entry:GetText()))
 if not n or n=='' then msg('Select a target or enter a name.'); return end
 TPNH_DB[mode][n]=true; TPNH_DB[mode=='include' and 'exclude' or 'include'][n]=nil
 entry:SetText(''); entry:ClearFocus(); page=1; refreshNames()
end
local hiddenTab=button(management,'Hidden Names',190,24,-48,function() mode='include'; page=1; refreshNames() end)
local excludedTab=button(management,'Excluded Names',190,224,-48,function() mode='exclude'; page=1; refreshNames() end)
button(management,'Add Name',185,24,-110,function() addName(false) end)
button(management,'Add Target',185,224,-110,function() addName(true) end)
entry:SetScript('OnEnterPressed',function() addName(false) end)
entry:SetScript('OnEscapePressed',function() this:ClearFocus() end)
for i=1,7 do
 local index=i
 local t=management:CreateFontString(nil,'OVERLAY','GameFontHighlight'); t:SetWidth(285); t:SetJustifyH('LEFT'); t:SetPoint('TOPLEFT',management,'TOPLEFT',26,-147-(i-1)*28)
 local b=button(management,'Remove',85,328,-142-(i-1)*28,function()
  local n=names[(page-1)*7+index]; if n then TPNH_DB[mode][n]=nil; refreshNames() end
 end)
 rows[i]={label=t,button=b}
end
refreshNames=function()
 initDB(); names={}
 for n,v in pairs(TPNH_DB[mode]) do if v then table.insert(names,n) end end
 table.sort(names); local pages=math.max(1,math.ceil(table.getn(names)/7)); page=math.max(1,math.min(page,pages))
 for i=1,7 do local n=names[(page-1)*7+i]; rows[i].label:SetText(n or ''); if n then rows[i].button:Show() else rows[i].button:Hide() end end
 count:SetText((mode=='include' and 'Hidden' or 'Excluded')..': '..table.getn(names)..'   Page '..page..'/'..pages)
end
button(management,'Previous',90,24,-365,function() page=page-1; refreshNames() end)
button(management,'Next',90,120,-365,function() page=page+1; refreshNames() end)
StaticPopupDialogs['TPNH_CLEAR_NAMES']={text='Clear all names in the selected list?',button1='Clear',button2='Cancel',timeout=0,whileDead=1,hideOnEscape=1,OnAccept=function() if management.clearMode then TPNH_DB[management.clearMode]={}; refreshNames() end end}
button(management,'Clear All',100,314,-365,function() management.clearMode=mode; StaticPopup_Show('TPNH_CLEAR_NAMES') end)
management:SetScript('OnShow',function() refreshNames() end)
commandsWindow=window('TPNHCommandsWindow',490,455,'Commands')
local lines={
 '/tpnh [config | settings] - Toggle settings',
 '/tpnh manage - Manage saved names',
 '/tpnh help | commands - Show this list',
 '/tpnh add [name] - Hide name or target',
 '/tpnh exclude [name] - Keep name or target visible',
 '/tpnh remove [name] - Remove manual rules',
 '/tpnh learn - Save selected non-player name',
 '/tpnh list - Print saved names in chat',
 '/tpnh enable | disable - Toggle filtering',
 '/tpnh totems on/off - Totem filter',
 '/tpnh pets on/off - Pet filter',
 '/tpnh npcs on/off - Known NPC filter',
 '/tpnh nonpvp on/off - Known enemy non-PvP filter',
 '/tpnh status - Show filter status',
 '/tpnh debug - Toggle debug output',
 '/tpnh inspect - Show nameplate counts',
 '/tpnh diagnose - Inspect matching frames'
}
for i,line in ipairs(lines) do local t=commandsWindow:CreateFontString(nil,'OVERLAY','GameFontHighlight'); t:SetPoint('TOPLEFT',commandsWindow,'TOPLEFT',24,-48-(i-1)*22); t:SetText(line) end
button(panel,'Manage Names',145,24,-310,function() management:Show() end)
button(panel,'Commands',145,185,-310,function() commandsWindow:Show() end)
