-- DUY_DUY_EVENT_MODULE_V1
-- duyvip209: file local event 1.lua -> GitHub event.lua.
-- Chỉ chứa logic tính năng, không dựng GUI/đọc config hoặc bật worker khi load.
-- MỤC LỤC: AF-01 API | AF-02 Dọn mục tiêu | AF-03 Chọn mục tiêu
-- AF-04 Lượt farm | AF-05 Dừng | AF-06 Callback toggle/worker.
-- ST-CORE: session/baseline | ST-INFO1: coin/slot/zone | ST-INFO2: pet/h, egg/h
-- ST-PETS: gộp pet, phân loại và chọn damage cao nhất. Không dựng GUI trong file này.
-- Mỗi chức năng mới có khối BEGIN/END và mã riêng; không trộn state/helper
-- của nó vào khối Auto Farm. GUI/config/auto-save luôn ở UI1.lua.
local features = {}
-- ============================================================================
-- [AUTO FARM] BEGIN — flag AutoFarm; toàn bộ helper/worker dưới đây thuộc nút này
local player = game:GetService("Players").LocalPlayer
local run

-- 1. API game chỉ nạp khi bật Auto Farm.
-- [AF-01] DEPENDENCIES — chỉ lấy API game khi bật
local dependencies
local function getDependencies()
    if dependencies then return dependencies end
    local library = game:GetService("ReplicatedStorage"):WaitForChild("Library",10)
    assert(library,"Game Library is unavailable")
    local client = library:WaitForChild("Client",10)
    assert(client,"Game Client is unavailable")
    local loaded = {
        map = require(client.MapCmds),
        playerPet = require(client.PlayerPet),
        breakables = require(client.BreakableFrontend),
        network = require(client.Network),
        zoneParentType = require(library.Types.Breakables).ParentType.Zone,
    }
    dependencies = loaded
    return loaded
end

-- 2. Chỉ dọn mục tiêu do chính lượt Auto Farm này đã gán.
-- [AF-02] TARGET CLEANUP — dọn mục tiêu của lượt farm, không đổi config/UI
local function clearTargets(state)
    local api = dependencies
    if api then
        for _,pet in pairs(api.playerPet.GetByPlayer(player) or {}) do
            local uid = pet.euid and state.assigned[pet.euid]
            if uid and pet:GetTargetType()=="Breakable" and pet:GetTargetValue()==uid then
                pet:ClearTarget()
            end
        end
    end
    table.clear(state.assigned)
end

-- [AF-03] TARGET FILTER — chọn đúng zone, còn máu, đúng owner, được phép đánh
local function getTargets(api, zone)
    local things = workspace:FindFirstChild("__THINGS")
    local folder = things and things:FindFirstChild("Breakables")
    local targets = {}
    if not folder then return targets end
    for _,model in ipairs(folder:GetChildren()) do
        if model:GetAttribute("ParentType")==api.zoneParentType
            and model:GetAttribute("ParentID")==zone then
            local uid = model:GetAttribute("BreakableUID")
            local data = uid and api.breakables.Get(uid)
            local owner = data and data.modifier and data.modifier.Owner
            if data and type(data.health)=="number" and data.health>0
                and not data.disableDamage and (not owner or owner==player.Name) then
                targets[#targets+1] = {uid=uid, health=data.health}
            end
        end
    end
    table.sort(targets,function(a,b)
        if a.health~=b.health then return a.health<b.health end
        return tostring(a.uid)<tostring(b.uid)
    end)
    return targets
end

-- 3. Một lượt farm, không đổi pet đang trang bị và không di chuyển nhân vật.
-- [AF-04] FARM STEP — kiểm vùng, chia pet, gửi bulk/tap và giới hạn tần suất
local function step(state)
    local api = getDependencies()
    if not state.active or run~=state then return end
    local character = player.Character
    local humanoid = character and character:FindFirstChildOfClass("Humanoid")
    local zone = humanoid and humanoid.Health>0 and api.map.IsInDottedBox()
        and api.map.GetCurrentZone() or nil
    if zone~=state.zone then
        clearTargets(state)
        state.zone = zone
        state.nextSend = 0
    end
    if not zone then return end
    local targets = getTargets(api,zone)
    if #targets==0 then clearTargets(state); return end
    local eligible, counts, assignments, idle = {}, {}, {}, {}
    for _,target in ipairs(targets) do eligible[target.uid] = true end
    for _,pet in pairs(api.playerPet.GetByPlayer(player) or {}) do
        local id = pet.euid
        if id then
            local uid = state.assigned[id]
            if uid and eligible[uid] then
                assignments[id] = uid
                counts[uid] = (counts[uid] or 0)+1
            else
                idle[#idle+1] = id
            end
        end
    end
    for _,id in ipairs(idle) do
        local best = targets[1].uid
        for _,target in ipairs(targets) do
            if (counts[target.uid] or 0)<(counts[best] or 0) then best = target.uid end
            if not counts[best] then break end
        end
        assignments[id] = best
        counts[best] = (counts[best] or 0)+1
    end
    if not state.active or run~=state then return end
    local changed = false
    for id,uid in pairs(assignments) do
        if state.assigned[id]~=uid then changed = true; break end
    end
    state.assigned = assignments
    local now = os.clock()
    if next(assignments) and (changed or now>=state.nextSend) then
        api.network.Fire("Breakables_JoinPetBulk",assignments)
        state.nextSend = now+1
    end
    if state.active and run==state then
        api.network.UnreliableFire("Breakables_PlayerDealDamage",targets[1].uid)
    end
end

-- 4. Lifecycle: tắt/reload không để worker của lượt cũ tiếp tục gửi lệnh.
-- [AF-05] STOP — chặn worker cũ và trả mục tiêu; được UI1 gọi khi đóng/reload
local function stop()
    local previous = run
    run = nil
    if previous then
        previous.active = false
        local ok, problem = pcall(clearTargets,previous)
        if not ok then warn("[Duy Duy / Auto Farm] Cleanup: "..tostring(problem)) end
    end
end
-- Khi thêm tính năng mới, Stop của module phải dừng cả worker mới đó.
features.Stop = stop

-- 5. KHAI BÁO TÍNH NĂNG — thêm logic nút mới tại đây.
-- [AF-06] TOGGLE CALLBACK — bật/tắt và quản lý đúng một worker AutoFarm
features.AutoFarm = {
    duy = function(on)
        assert(type(on)=="boolean","AutoFarm requires true/false")
        if not on then stop(); return end
        if run and run.active then return end
        local state = {active=true,assigned={},nextSend=0}
        run = state
        task.defer(function()
            local lastError
            while state.active and run==state do
                local ok, problem = pcall(step,state)
                if not ok and tostring(problem)~=lastError then
                    lastError = tostring(problem)
                    warn("[Duy Duy / Auto Farm] "..lastError)
                elseif ok then lastError = nil end
                task.wait(ok and 0.25 or 2)
            end
        end)
    end,
}

-- [AUTO FARM] END
-- ============================================================================

-- ============================================================================
-- [ST-CORE] BEGIN — chỉ đọc dữ liệu/tính toán, không tạo GUI hoặc worker.
do
local input = ...
if type(input)~="table" then input={} end
local clock = input.clock or os.clock
local startedAt = input.startedAt or clock()
local statsApi, base = nil, {}
local petCache, petCacheAt
local function statsDependencies()
    if statsApi then return statsApi end
    local lib=assert(game:GetService("ReplicatedStorage"):WaitForChild("Library",10),"Game Library unavailable")
    statsApi={
        save=require(lib.Client.Save), currency=require(lib.Client.CurrencyCmds),
        map=require(lib.Client.MapCmds), pets=require(lib.Client.PetCmds),
        eggs=require(lib.Client.EggCmds), zones=require(lib.Directory.Zones),
        directory=require(lib.Directory.Pets), items=require(lib.Items),
        calc=require(lib.Balancing.CalcPetPower), constants=require(lib.Balancing.Constants),
    }
    return statsApi
end
local function validNumber(value)
    return type(value)=="number" and value==value and value>-math.huge and value<math.huge
end
local function rate(value, key, now)
    if not validNumber(value) then return nil end
    if base[key]==nil then base[key]=value end
    local elapsed=math.max(0,now-startedAt)
    if elapsed<3600 then return nil end
    return (value-base[key])*3600/elapsed
end
local stats={}
features.Statistics=stats
-- [ST-CORE] END

-- ============================================================================
-- [ST-PETS] BEGIN — phân loại, gộp biến thể, chọn pet damage và cache mỗi5s.
function stats.ReadInventory()
    local now=clock()
    if petCache and now-petCacheAt<5 then return petCache end
    local api=statsDependencies()
    local data=api.save.Get()
    if not data or type(data.Inventory)~="table" then return nil end
    local rawPets=data.Inventory.Pet or {}
    if type(rawPets)~="table" then return nil end
    local rows,groups,powerGroups={}, {}, {}
    local counts={Huge=0,Titanic=0,Gargantuan=0}
    local best,bestPower
    local scanned=0
    for _,entry in pairs(table.clone(rawPets)) do
        scanned+=1
        if scanned%128==0 then task.wait() end
        local definition=api.directory[entry.id]
        if not definition then continue end
        local amount=validNumber(entry._am) and math.max(0,math.floor(entry._am)) or 1
        if amount==0 then continue end
        local kind=definition.gargantuan and "Gargantuan" or definition.titanic and "Titanic"
            or definition.huge and "Huge" or nil
        local key=tostring(entry.id)..":"..tostring(entry.pt or 0)..":"..tostring(entry.sh==true)
        if kind then
            counts[kind]+=amount
            local record=groups[key]
            if not record then
                local item=api.items.From("Pet",table.clone(entry))
                record={key=key,name=item:GetName(),icon=item:GetIcon(),kind=kind,amount=0}
                groups[key]=record
                rows[#rows+1]=record
            end
            record.amount+=amount
        elseif (definition.exclusiveLevel or 0)==0 then
            local record=powerGroups[key]
            if not record then
                local multiplier=api.constants.DamageMultipliers[entry.pt or 0] or 1
                if entry.sh==true then multiplier*=api.constants.ShinyDamageMultiplier end
                record={entry=entry,amount=0,power=api.calc(definition,multiplier),key=key}
                powerGroups[key]=record
            end
            record.amount+=amount
            if validNumber(record.power) and (not bestPower or record.power>bestPower
                or (record.power==bestPower and record.key<best.key)) then
                best,bestPower=record,record.power
            end
        end
    end
    local order={Gargantuan=1,Titanic=2,Huge=3}
    table.sort(rows,function(a,b)
        if order[a.kind]~=order[b.kind] then return order[a.kind]<order[b.kind] end
        if a.name~=b.name then return a.name<b.name end
        return a.key<b.key
    end)
    if best then
        local item=api.items.From("Pet",table.clone(best.entry))
        rows[#rows+1]={key="best:"..best.key,name=item:GetName(),icon=item:GetIcon(),
            kind="Best damage",amount=best.amount,power=bestPower}
    end
    local signature={}
    for _,row in ipairs(rows) do
        signature[#signature+1]=row.key.."|"..row.amount.."|"..row.name.."|"..tostring(row.icon)
    end
    petCache={rows=rows,counts=counts,signature=table.concat(signature,"\n")}
    petCacheAt=now
    for kind,value in pairs(counts) do if base[kind]==nil then base[kind]=value end end
    return petCache
end
-- [ST-PETS] END

-- ============================================================================
-- [ST-INFO1] BEGIN — coin/diamond, zone đang đứng, slot và uptime.
function stats.ReadInfo1()
    local api=statsDependencies()
    local data=api.save.Get()
    if not data then return nil end
    local now=clock()
    local coins,diamonds=api.currency.Get("Coins"),api.currency.Get("Diamonds")
    local zone="X"
    if api.map.IsInDottedBox() then
        local id=api.map.GetCurrentZone()
        if id then
            local d=api.zones[id]
            zone=d and tostring(d.ZoneNumber).." - "..tostring(d.ZoneName or id) or tostring(id)
        end
    end
    local equipped=api.pets.GetEquipped()
    local petCount=0
    if type(equipped)=="table" then for _ in pairs(equipped) do petCount+=1 end end
    return {coins=coins,diamonds=diamonds,coinRate=rate(coins,"Coins",now),
        diamondRate=rate(diamonds,"Diamonds",now),zone=zone,
        petSlots=api.pets.GetMaxEquipped(),equipped=petCount,eggSlots=api.eggs.GetMaxHatch(),
        elapsed=math.max(0,now-startedAt)}
end
-- [ST-INFO1] END

-- ============================================================================
-- [ST-INFO2] BEGIN — tổng pet hiếm và tốc độ trứng thực tế, không đếm lượt animation.
local eggBase,eggBaseAt,lastEggCount
function stats.ReadInfo2()
    local inventory=stats.ReadInventory()
    if not inventory then return nil end
    local data=statsDependencies().save.Get()
    local now=clock()
    local hatched=data and data.EggsHatched
    if validNumber(hatched) then
        if eggBase==nil then
            eggBase,eggBaseAt=hatched,now
        elseif lastEggCount and hatched<lastEggCount then
            -- Counter reset: đợi đủ một giờ dữ liệu mới, không hiện tốc độ âm.
            eggBase,eggBaseAt=hatched,now
        end
        lastEggCount=hatched
    end
    local eggRate
    if validNumber(hatched) and eggBaseAt and now-eggBaseAt>=3600 then
        eggRate=(hatched-eggBase)*3600/(now-eggBaseAt)
    end
    local out={counts=inventory.counts,eggRate=eggRate,rates={}}
    for kind,value in pairs(inventory.counts) do
        local growth=rate(value,kind,now)
        if growth and growth>0 then out.rates[kind]=growth end
    end
    return out
end
function stats.Start()
    stats.ReadInfo1()
    stats.ReadInventory()
    stats.ReadInfo2()
end
-- [ST-INFO2] END
end
-- [STATISTICS] END

-- CHỨC NĂNG MỚI: thêm khối riêng tại đây, trước return features.
return features
