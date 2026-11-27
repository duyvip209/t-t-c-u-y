-- DUY_DUY_EVENT_MODULE_V1
-- duyvip209: file local event 1.lua -> GitHub event.lua.
-- Chỉ chứa logic tính năng, không dựng GUI/đọc config hoặc bật worker khi load.
-- MỤC LỤC: AF-01 API | AF-02 Dọn mục tiêu | AF-03 Chọn mục tiêu
-- AF-04 Lượt farm | AF-05 Dừng | AF-06 Callback toggle/worker.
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
-- CHỨC NĂNG MỚI: thêm khối riêng tại đây, trước return features.
return features
