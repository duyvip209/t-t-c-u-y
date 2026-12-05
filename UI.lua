-- duyvip209/t-t-c-u-y: local UI1.lua -> GitHub UI.lua.
-- Launcher: getgenv().DuyDuyConfig = {toggles={EventStoreFastFarm=true}}
-- Sau khi nạp: getgenv().DuyDuyUI:Set("EventStoreFastFarm",true/false)
-- Config độc lập: duy duy/<UserId>/duy duy.json.
-- MỤC LỤC (Ctrl+F theo mã):
-- UI-00 Khởi chạy | UI-01 Registry | UI-02 Đọc/ghi config | UI-03 Tải event
-- UI-04 Runtime/auto-save/cleanup | UI-05 Mẫu native | UI-06 Hàm style
-- UI-07 Khung/resize | UI-08 Logo | UI-09 Cuộn chung | UI-10 Thông tin
-- UI-11 Inventory | UI-12 Bố cục chức năng | UI-13 Hàm tạo nút
-- UI-14 Áp config lúc mở | UI-15 KHAI BÁO NÚT | UI-16 Khởi tạo có cleanup
-- UI-STATS-INFO1/INFO2/PETS: render ba vùng; UI-STATS-WORKER: cập nhật/dọn.
-- Tìm lỗi: không lưu -> UI-02/UI-04; sai bố cục -> UI-06..UI-12;
-- bấm không chạy -> UI-13 rồi logic AF-* trong event 1.lua.
-- ============================================================================
-- [UI-00] KHỞI CHẠY / NHẬN CẤU HÌNH NGOÀI
local state = ...
local scriptStartedAt = os.clock()
local env = getgenv()
local launchConfig = env.DuyDuyConfig
env.DuyDuyConfig = nil
if type(launchConfig)~="table" then launchConfig = {} end
local RAW_BASE = "https://raw.githubusercontent.com/duyvip209/t-t-c-u-y/refs/heads/main/"

-- 1. REGISTRY: ui_controls.lua đóng gói nguyên nguồn, không tải registry ngoài.
-- [UI-01] BEGIN REGISTRY — dùng chung cho UI và API bên ngoài
local createRegistry = (function()
-- Registry chung cho bố cục UI và điều khiển từ launcher/script bên ngoài.
return function(window)
    local api = { ready = false }
    local records, order = {}, {}
    local function copy(value)
        if type(value) ~= "table" then return value end
        local result = {}
        for key, entry in pairs(value) do result[key] = copy(entry) end
        return result
    end
    local function record(id)
        return assert(records[id], "Không có control: " .. tostring(id))
    end
    -- Native game UI previews can register controls without creating a Rayfield tab.
    function api:Register(id, kind, control, callback, metadata)
        assert(type(id) == "string" and not records[id], "Trùng/sai flag control: " .. tostring(id))
        assert(kind == "toggle" or kind == "input" or kind == "dropdown" or kind == "button", "Loại control chưa hỗ trợ")
        metadata = metadata or {}
        records[id] = {kind=kind, control=control, callback=callback,
            name=metadata.name or id, tab=metadata.tab or "external"}
        order[#order+1] = id
        return control
    end
    function api:Unregister(id)
        if not records[id] then return end
        records[id] = nil
        local index = table.find(order, id)
        if index then table.remove(order, index) end
    end
    function api:Get(id)
        return copy(record(id).control.value)
    end
    function api:Set(id, value)
        local entry = record(id)
        assert(entry.kind ~= "button", "Dùng Press để bấm nút: " .. id)
        if entry.kind == "toggle" then assert(type(value) == "boolean", id .. " cần true/false") end
        if entry.kind == "input" then
            assert(type(value) == "string" or type(value) == "number", id .. " cần chuỗi/số")
        end
        if entry.kind == "dropdown" then
            local requested = type(value) == "table" and value or { value }
            for _, name in ipairs(requested) do
                assert(table.find(entry.control.options, name), id .. " không có lựa chọn: " .. tostring(name))
            end
        end
        -- Cập nhật hình thức im lặng rồi gọi cùng callback, chờ xong trước lệnh tiếp.
        entry.control:Set(copy(value), true)
        local actual = entry.control.value
        if entry.kind == "dropdown" then
            actual = entry.control.multiSelect and actual or actual[1]
        end
        if entry.callback then entry.callback(copy(actual)) end
        return self:Get(id)
    end
    function api:Press(id)
        local entry = record(id)
        assert(entry.kind == "button", "Control không phải nút: " .. id)
        if entry.callback then return entry.callback() end
    end
    function api:List()
        local result = {}
        for _, id in ipairs(order) do
            local entry = records[id]
            result[#result + 1] = { id = id, name = entry.name, type = entry.kind, tab = entry.tab }
        end
        return result
    end
    function api:Snapshot()
        local result = {}
        for _, id in ipairs(order) do
            if records[id].kind ~= "button" then result[id] = self:Get(id) end
        end
        return result
    end
    function api:Apply(values, phase)
        values = values or {}
        -- Báo lỗi flag sai thay vì âm thầm bỏ qua.
        for id in pairs(values) do
            assert(record(id).kind ~= "button", "Đặt nút trong actions: " .. id)
        end
        -- Class được tạo trước Item; cấu hình chạy trước toggle.
        for _, toggles in ipairs({ false, true }) do
            for _, id in ipairs(order) do
                local entry = records[id]
                if (entry.kind == "toggle") == toggles and values[id] ~= nil
                    and (not phase or (phase == "toggles") == toggles) then
                    self:Set(id, values[id])
                end
            end
        end
    end
    function api:Run(actions)
        for _, action in ipairs(actions or {}) do
            assert(type(action) == "table", "Mỗi action cần là bảng {set=..., value=...} hoặc {press=...}")
            if action.set then self:Set(action.set, action.value)
            elseif action.press then self:Press(action.press)
            else error("Action thiếu set hoặc press") end
        end
    end
    function api:WrapTab(tab, tabName)
        -- Dùng chung một luồng dọc trên Tab để giữ đúng thứ tự Create... .
        -- Group của Rayfield thiếu CreateInput; tách control sang nhiều parent
        -- khiến section đứng sai chỗ. Group qua registry là nhóm logic, không
        -- tạo thêm parent/column và không tự gom toggle lên đầu.
        local function wrap(container)
            return setmetatable({}, { __index = function(_, method)
                if method == "CreateGroup" then
                    return function(_, _props) return wrap(container) end
                end
                local kinds = { CreateToggle = "toggle", CreateInput = "input", CreateDropdown = "dropdown", CreateButton = "button" }
                local kind = kinds[method]
                if kind then
                    return function(_, props)
                        local options = {}
                        for key, value in pairs(props) do options[key] = value end
                        local id = props.flag or (tabName .. "/" .. props.name)
                        assert(not records[id], "Trùng flag control: " .. id)
                        local control = container[method](container, options)
                        api:Register(id, kind, control, props.callback, {name=props.name, tab=tabName})
                        return control
                    end
                end
                if type(container[method]) == "function" then
                    return function(_, ...) return container[method](container, ...) end
                end
                return container[method]
            end })
        end
        return wrap(tab)
    end
    return api
end
end)()

-- 2. CONFIG / MODULE / LIFECYCLE — phần ổn định, ít cần sửa.
-- [UI-01] END REGISTRY
-- ============================================================================
-- [UI-02] CONFIG — đường dẫn, đọc JSON và ghi JSON; không chạy tính năng
local http = game:GetService("HttpService")
local players = game:GetService("Players")
local player = players.LocalPlayer
local configFolder = "duy duy/"..tostring(player.UserId)
local configPath = configFolder.."/duy duy.json"
local disk = state and state.configIO or {
    read=readfile, write=writefile, exists=isfile, mkdir=makefolder,
}
local savedMode
local selectedMode
local savedByMode={}
local function loadConfig()
    if type(disk.read)~="function" or type(disk.exists)~="function" then return {} end
    local ok, result = pcall(function()
        if not disk.exists(configPath) then return {} end
        local data = http:JSONDecode(disk.read(configPath))
        assert(type(data)=="table" and data.version==1 and type(data.controls)=="table")
        savedMode=(data.mode=="rank" or data.mode=="event") and data.mode or nil
        if type(data.modes)=="table" then savedByMode=data.modes end
        return data.controls
    end)
    if not ok then warn("[Duy Duy] Cannot read saved config; using defaults."); return {} end
    return result
end
local function writeConfig(values)
    if type(disk.write)~="function" then
        warn("[Duy Duy] Executor does not support config saving.")
        return false
    end
    local ok = pcall(function()
        if type(disk.mkdir)=="function" then
            pcall(disk.mkdir,"duy duy")
            pcall(disk.mkdir,configFolder)
        end
        if selectedMode then savedByMode[selectedMode]=values end
        disk.write(configPath,http:JSONEncode({version=1,mode=selectedMode,controls=values,modes=savedByMode}))
    end)
    if not ok then warn("[Duy Duy] Cannot write config file.") end
    return ok
end
local previous = env.DuyDuyController
if previous and previous.Stop then previous.Stop() end
-- [UI-03] MODULE LOADER — tải/kiểm tra event.lua của209
local function normalizeModuleSource(source)
    if type(source)~="string" then return source end
    return (source:gsub("^"..string.char(239,187,191),""):gsub("^%s+",""))
end
local source = state and state.eventSource or game:HttpGet(RAW_BASE.."event.lua")
source=normalizeModuleSource(source)
-- Không chạy file event.lua cũ (nó tự dựng UI và bật worker khi load).
assert(type(source)=="string" and source:find("-- DUY_DUY_EVENT_MODULE_V1",1,true)==1,
    "Upload event 1.lua as event.lua to duyvip209 before using this UI.")
local eventChunk, compileProblem = loadstring(source,"@duyvip209/event.lua")
assert(eventChunk,compileProblem)
local eventContext = state and state.eventContext or {}
if type(eventContext)~="table" then eventContext={} end
if eventContext.startedAt==nil then eventContext.startedAt=scriptStartedAt end
local features = eventChunk(eventContext)
assert(type(features)=="table" and type(features.Stop)=="function"
    and type(features.Statistics)=="table",
    "Update event 1.lua as event.lua: statistics module is required")
-- [UI-04] RUNTIME — thay bản cũ, auto-save, API và dọn UI/worker khi đóng
local savedControls = loadConfig()
local requestedRank,requestedEvent
for _,key in ipairs({"controls","toggles","flags"}) do
 for id,value in pairs(type(launchConfig[key])=="table" and launchConfig[key] or {}) do
  if id=="AutoRank" and value==true then requestedRank=true end
  if type(id)=="string" and id:match("^EventStore") and value==true then requestedEvent=true end
 end
end
selectedMode=launchConfig.mode or (requestedRank and "rank") or (requestedEvent and "event") or savedMode or (savedControls.AutoRank and "rank") or "event"
assert(selectedMode=="rank" or selectedMode=="event","mode must be rank or event")
if type(savedByMode[selectedMode])=="table" then savedControls=savedByMode[selectedMode] end
local function oppositeModeControl(id)
 if type(id)~="string" then return false end
 return selectedMode=="rank" and id:match("^EventStore")~=nil
  or selectedMode=="event" and (id=="AutoRank" or id=="AutoRebirth" or id=="RankMastery99")
end
local registry = createRegistry(nil)
local connections, registered = {}, {}
local restoring = true
local saveJob
local statsJob
local gui = Instance.new("ScreenGui")
gui.Name = "DuyDuyAdminCommand"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.ScreenInsets = Enum.ScreenInsets.None
gui.DisplayOrder = 1500
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
local controller = {gui=gui,registry=registry,configPath=configPath,stopped=false}
local settings
local rankFeatures

local function cancelSave()
    if saveJob then pcall(task.cancel,saveJob); saveJob=nil end
end
local function saveNow()
    cancelSave()
    return writeConfig(registry:Snapshot())
end
local function scheduleSave()
    if restoring or controller.stopped then return end
    cancelSave()
    saveJob = task.delay(0.35,function()
        saveJob=nil
        if not controller.stopped then writeConfig(registry:Snapshot()) end
    end)
end
local originalSet = registry.Set
function registry:Set(id,value)
    assert(not controller.stopped,"Duy Duy UI has stopped")
    local result = originalSet(self,id,value)
    scheduleSave()
    return result
end
function registry:Save()
    assert(not controller.stopped,"Duy Duy UI has stopped")
    return saveNow()
end
local function stop()
    if controller.stopped then return end
    controller.stopped = true
    registry.ready = false
    if statsJob then pcall(task.cancel,statsJob); statsJob=nil end
    if rankFeatures then pcall(rankFeatures.Stop) end
    if settings then pcall(settings.Stop) end
    local ok = pcall(features.Stop)
    if not ok then warn("[Duy Duy] Feature cleanup failed.") end
    -- Giữ lựa chọn đã lưu; dừng worker không phải là người dùng tắt toggle.
    if not restoring then saveNow() else cancelSave() end
    for _,connection in ipairs(connections) do connection:Disconnect() end
    table.clear(connections)
    for _,id in ipairs(registered) do registry:Unregister(id) end
    table.clear(registered)
    gui:Destroy()
end
controller.Stop = stop
env.DuyDuyController = controller
env.DuyDuyUI = registry
if state and state.onCleanup then state.onCleanup(stop) end
connections[#connections+1] = gui.Destroying:Connect(stop)

-- ============================================================================
-- [UI-05] NATIVE TEMPLATES — chờ giao diện game tải xong, lỗi có cleanup
local function buildUI()
local pg = player:WaitForChild("PlayerGui")
-- Ưu tiên mẫu game, nhưng không phụ thuộc GUI game còn tồn tại/đã tải.
local templateStorage=Instance.new("Folder")
templateStorage.Name="StyleTemplates"
templateStorage.Parent=gui
local fallbackPanel=Instance.new("Frame")
fallbackPanel.Visible=false
fallbackPanel.BackgroundColor3=Color3.fromRGB(255,255,255)
fallbackPanel.Parent=templateStorage
local corner=Instance.new("UICorner")
corner.CornerRadius=UDim.new(0,14)
corner.Parent=fallbackPanel
local stroke=Instance.new("UIStroke")
stroke.Color=Color3.fromRGB(48,49,55)
stroke.Thickness=3
stroke.Parent=fallbackPanel
local fallbackTitle=Instance.new("TextLabel")
fallbackTitle.Name="Title"
fallbackTitle.BackgroundTransparency=1
fallbackTitle.Font=Enum.Font.FredokaOne
fallbackTitle.TextColor3=Color3.new(1,1,1)
fallbackTitle.TextScaled=true
fallbackTitle.Parent=fallbackPanel
stroke:Clone().Parent=fallbackTitle
local function fallbackButton(top,bottom)
 local b=Instance.new("ImageButton")
 b.Visible=false
 b.BackgroundColor3=Color3.new(1,1,1)
 b.Image=""
 b.Parent=templateStorage
 local g=Instance.new("UIGradient")
 g.Color=ColorSequence.new(top,bottom)
 g.Rotation=90
 g.Parent=b
 corner:Clone().Parent=b
 stroke:Clone().Parent=b
 local label=fallbackTitle:Clone()
 label.Name="TextLabel"
 label.Size=UDim2.fromScale(1,1)
 label.Parent=b
 return b
end
local fallbackRed=fallbackButton(Color3.fromRGB(255,86,106),Color3.fromRGB(224,25,64))
local fallbackGreen=fallbackButton(Color3.fromRGB(163,255,45),Color3.fromRGB(52,189,0))
local function nativePath(...)
 if state and state.nativeTemplates==false then return nil end
 local node=pg
 for _,part in ipairs({...}) do node=node and node:FindFirstChild(part) end
 return node
end
local panelTemplate=nativePath("HatchSettings","Frame")
if not panelTemplate or not panelTemplate:IsA("GuiObject") then panelTemplate=fallbackPanel end
local titleTemplate=panelTemplate:FindFirstChild("Title")
if not titleTemplate or not titleTemplate:IsA("TextLabel") then titleTemplate=fallbackTitle end
local function buttonTemplate(id,fallback)
 local found=nativePath("Message","Frame","Contents",id)
 if found and found:IsA("ImageButton") then
  local label=found:FindFirstChild("TextLabel")
  if label and label:IsA("TextLabel") then return found end
 end
 return fallback
end
local redTemplate=buttonTemplate("No",fallbackRed)
local greenTemplate=buttonTemplate("Yes",fallbackGreen)
local dividerTemplate=nativePath("Inventory","Frame","Main","Pets","Title","div")
if dividerTemplate and not dividerTemplate:IsA("GuiObject") then dividerTemplate=nil end

-- 3. STYLE / KHUNG NATIVE — giữ bố cục đã chốt.
-- [UI-06] STYLE HELPERS — clone hình thức, font, viền, gradient, header, button
local surface = Instance.new("Frame")
surface.Name = "Viewport"
surface.Size = UDim2.fromScale(1,1)
surface.BackgroundTransparency = 0
surface.BackgroundColor3 = Color3.new(1,1,1)
surface.Parent = gui

-- Chỉ sao chép các lớp hình thức, không mang mã game hay hành động gốc theo.
local function visualClone(source)
    local copy = source:Clone()
    for _, object in ipairs(copy:GetDescendants()) do
        if object:IsA("LuaSourceContainer") then object:Destroy() end
    end
    return copy
end
local function decorate(frame, patterned, thickness)
    for _, child in ipairs(panelTemplate:GetChildren()) do
        if child:IsA("UICorner") or child:IsA("UIStroke")
            or (patterned and (child.Name == "background" or child.Name == "shadow")) then
            local copy = visualClone(child)
            if copy:IsA("UIStroke") then copy.Thickness = thickness end
            copy.Parent = frame
        end
    end
end
local function frame(parent, name, x, y, w, h, patterned, thickness)
    local box = Instance.new("Frame")
    box.Name = name
    box.BackgroundColor3 = panelTemplate.BackgroundColor3
    box.BorderSizePixel = 0
    box.Position = UDim2.fromOffset(x,y)
    box.Size = UDim2.fromOffset(w,h)
    box.ClipsDescendants = false
    box.Parent = parent
    decorate(box, patterned, thickness or 2)
    return box
end
local function text(parent, value, x, y, w, h, dark)
    local label = visualClone(titleTemplate)
    for _, child in ipairs(label:GetChildren()) do
        if not child:IsA("UIStroke") then child:Destroy() end
    end
    label.Name = "Label"
    label.AnchorPoint = Vector2.zero
    label.Position = UDim2.fromOffset(x,y)
    label.Size = UDim2.fromOffset(w,h)
    label.Text = value
    label.TextScaled = true
    label.Visible = true
    label.BackgroundTransparency = 1
    label.ZIndex = 5
    if dark then
        label.TextColor3 = Color3.fromRGB(69,70,76)
        local outline = label:FindFirstChildOfClass("UIStroke")
        if outline then outline:Destroy() end
    else
        local outline = label:FindFirstChildOfClass("UIStroke")
        if outline then outline.Thickness = 2.5 end
    end
    label.Parent = parent
    return label
end
local function gradientFrom(source, destination)
    for _, child in ipairs(destination:GetChildren()) do
        if child:IsA("UIGradient") then child:Destroy() end
    end
    local gradient = source:FindFirstChildOfClass("UIGradient")
    if gradient then gradient:Clone().Parent = destination end
end
local function header(parent, value, width)
    local strip = Instance.new("Frame")
    strip.Name = "Heading"
    strip.BackgroundTransparency = 1
    strip.Size = UDim2.fromOffset(width,32)
    strip.ZIndex = 3
    strip.Parent = parent
    local titleWidth = math.min(width-72, math.max(150, (utf8.len(value) or #value)*13+12))
    local label = text(strip,value,(width-titleWidth)/2,4,titleWidth,24,true)
    label.TextXAlignment = Enum.TextXAlignment.Center
    local lineWidth = (width-titleWidth)/2-20
    for side=1,2 do
        local line = dividerTemplate and visualClone(dividerTemplate) or Instance.new("Frame")
        line.Name = "Divider"..side
        line.AnchorPoint = Vector2.new(0,0.5)
        line.Position = UDim2.fromOffset(side==1 and 8 or (width+titleWidth)/2+12,16)
        line.Size = UDim2.fromOffset(lineWidth,2)
        line.BorderSizePixel = 0
        line.ZIndex = 3
        if not dividerTemplate then
            line.BackgroundColor3 = Color3.new(0,0,0)
            line.BackgroundTransparency = 0.9
        end
        line.Parent = strip
    end
end
local function group(parent, name, x, y, w, h)
    local box = Instance.new("Frame")
    box.Name = name
    box.BackgroundTransparency = 1
    box.Position = UDim2.fromOffset(x,y)
    box.Size = UDim2.fromOffset(w,h)
    box.Parent = parent
    return box
end
local function button(parent, source, name, caption, x, y, w, h)
    local copy = visualClone(source)
    for _, child in ipairs(copy:GetChildren()) do
        if not child:IsA("UIGradient") and not child:IsA("UICorner") and not child:IsA("UIStroke") and child.Name ~= "TextLabel" then child:Destroy() end
    end
    copy.Name = name
    copy.AnchorPoint = Vector2.zero
    copy.Position = UDim2.fromOffset(x,y)
    copy.Size = UDim2.fromOffset(w,h)
    copy.Visible = true
    copy.Active = true
    copy.Selectable = true
    copy.ZIndex = 10
    copy.SliceScale = 0.65
    local label = copy:FindFirstChild("TextLabel")
    assert(label and label:IsA("TextLabel"), "Native button template is missing its label")
    label.Text = caption
    copy.Parent = parent
    return copy, label
end

-- [UI-07] MAIN PANEL — kích thước, căn tâm, bóng và co giãn màn hình
local panel = frame(surface,"Panel",0,0,740,460,true,4)
panel.AnchorPoint = Vector2.new(0.5,0.5)
panel.Position = UDim2.fromScale(0.5,0.5)
local scale = Instance.new("UIScale")
scale.Parent = panel
-- Bóng là sibling phía sau, tránh phủ xám lên nền trắng của panel.
local shadow = panel:FindFirstChild("shadow")
local shadowScale
if shadow and shadow:IsA("ImageLabel") then
    shadow.Name = "PanelShadow"
    shadow.AnchorPoint = panel.AnchorPoint
    shadow.Position = panel.Position
    shadow.Size = UDim2.fromOffset(775,495)
    shadow.ZIndex = 0
    shadow.Parent = surface
    shadowScale = Instance.new("UIScale")
    shadowScale.Parent = shadow
end
local function resize()
    local size = surface.AbsoluteSize
    scale.Scale = math.min(0.9,(size.X-40)/740,(size.Y-100)/460)
    scale.Scale = math.max(0.1,scale.Scale)
    if shadowScale then shadowScale.Scale = scale.Scale end
end
connections[#connections+1] = surface:GetPropertyChangedSignal("AbsoluteSize"):Connect(resize)

-- Tiêu đề và SideIcon giống Inventory: nổi trực tiếp trên mép, không có nền badge.
-- [UI-08] BRAND — ảnh pet, khoảng cách và chữ Admin Command
local badge = group(panel,"Brand",8,-31,350,64)
badge.ZIndex = 20
local lib = assert(game:GetService("ReplicatedStorage"):WaitForChild("Library",15),"Game Library is unavailable")
local cat = require(lib.Directory.Pets).Cat
local logo = Instance.new("ImageLabel")
logo.Name = "PetLogo"
logo.Image = cat and cat.thumbnail or ""
logo.BackgroundTransparency = 1
logo.AnchorPoint = Vector2.zero
logo.Position = UDim2.fromOffset(-17,-13)
logo.Size = UDim2.fromOffset(83,83)
logo.ScaleType = Enum.ScaleType.Fit
logo.ZIndex = 22
logo.Parent = badge
local name = text(badge,"Admin Command",73,11,263,42)
name.ZIndex = 22
name.TextXAlignment = Enum.TextXAlignment.Left

-- Một vùng cuộn chung cho toàn bộ nội dung; logo/tên/nút đóng giữ cố định.
-- [UI-09] SCROLL — chỉ một vùng cuộn chung, không tạo cuộn lồng
local scroll = Instance.new("ScrollingFrame")
scroll.Name = "Content"
scroll.BackgroundTransparency = 1
scroll.BorderSizePixel = 0
scroll.Position = UDim2.fromOffset(20,34)
scroll.Size = UDim2.new(1,-40,1,-54)
scroll.CanvasSize = UDim2.fromOffset(0,0)
scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
scroll.ScrollingDirection = Enum.ScrollingDirection.Y
scroll.ElasticBehavior = Enum.ElasticBehavior.WhenScrollable
scroll.VerticalScrollBarInset = Enum.ScrollBarInset.Always
scroll.ScrollBarThickness = 5
scroll.ScrollBarImageColor3 = Color3.fromRGB(100,102,110)
scroll.ScrollBarImageTransparency = 0.45
scroll.Active = true
scroll.ClipsDescendants = true
scroll.Parent = panel

-- Hai vùng thông tin để thiết kế nội dung sau.
-- [UI-10] INFORMATION — chỉ dựng nhãn; dữ liệu/tính toán nằm ở ST-INFO1/2.
local informationLabels={}
local informationBoxes={}
local rowCounts={8,10}
for index=1,2 do
    local box = group(scroll,"Information"..index,(index-1)*352,0,336,0)
    box.AutomaticSize=Enum.AutomaticSize.Y
    informationBoxes[index]=box
    header(box,"INFORMATION "..index,336)
    informationLabels[index]={}
    local rows=group(box,"Rows",8,36,320,0)
    rows.AutomaticSize=Enum.AutomaticSize.Y
    local layout=Instance.new("UIListLayout")
    layout.Padding=UDim.new(0,6)
    layout.SortOrder=Enum.SortOrder.LayoutOrder
    layout.Parent=rows
    for row=1,rowCounts[index] do
        local label=text(rows,"Wait...",0,0,320,24,true)
        label.Name="Row"..row
        label.LayoutOrder=row
        label.AutomaticSize=Enum.AutomaticSize.Y
        label.TextScaled=false
        label.TextSize=20
        if index==2 and row==8 then label.TextSize=15 end
        label.TextWrapped=true
        label.RichText=true
        label.TextXAlignment=Enum.TextXAlignment.Left
        label.TextYAlignment=Enum.TextYAlignment.Top
        informationLabels[index][row]=label
    end
end

-- Vùng kiểm tra kho; chưa đọc hoặc sửa inventory.
-- [UI-11] INVENTORY — sprite native, số lượng góc phải, tên đầy đủ xuống dòng.
local inventory = group(scroll,"Inventory",0,266,688,0)
inventory.AutomaticSize=Enum.AutomaticSize.Y
header(inventory,"CHECK INVENTORY",688)
local hint = text(inventory,"Wait...",20,42,648,28,true)
hint.TextScaled=false
hint.TextSize=17
hint.TextXAlignment = Enum.TextXAlignment.Center
hint.TextColor3 = Color3.fromRGB(135,137,144)
local petList=group(inventory,"Pets",0,38,688,0)
petList.AutomaticSize=Enum.AutomaticSize.Y
local petGrid=Instance.new("UIGridLayout")
petGrid.CellSize=UDim2.new(0.25,-12,0,122)
petGrid.CellPadding=UDim2.fromOffset(16,12)
petGrid.FillDirectionMaxCells=4
petGrid.SortOrder=Enum.SortOrder.LayoutOrder
petGrid.Parent=petList

-- Vùng chức năng; logic thực tế nằm trong event 1.lua (GitHub: event.lua).
-- [UI-12] FUNCTIONS LAYOUT — grid và tự tăng chiều dài nội dung
local functions = group(scroll,"Functions",0,354,688,0)
functions.AutomaticSize = Enum.AutomaticSize.Y
header(functions,"FUNCTIONS",688)
local list = group(functions,"List",0,36,688,0)
list.AutomaticSize = Enum.AutomaticSize.Y
local padding = Instance.new("UIPadding")
padding.PaddingLeft = UDim.new(0,8)
padding.PaddingRight = UDim.new(0,8)
padding.PaddingBottom = UDim.new(0,6)
padding.Parent = list
local grid = Instance.new("UIGridLayout")
grid.CellSize = UDim2.new(0.5,-8,0,66)
grid.CellPadding = UDim2.fromOffset(16,6)
grid.FillDirectionMaxCells = 2
grid.SortOrder = Enum.SortOrder.LayoutOrder
grid.Parent = list
local function repositionFunctions()
    local logicalHeight=inventory.AbsoluteSize.Y/math.max(0.1,scale.Scale)
    local y=inventory.Position.Y.Offset+logicalHeight+16
    if math.abs(functions.Position.Y.Offset-y)>0.5 then
        functions.Position=UDim2.fromOffset(0,y)
    end
end
connections[#connections+1]=inventory:GetPropertyChangedSignal("AbsoluteSize"):Connect(repositionFunctions)
connections[#connections+1]=inventory:GetPropertyChangedSignal("Position"):Connect(repositionFunctions)
local function repositionInventory()
    local height=math.max(informationBoxes[1].AbsoluteSize.Y,informationBoxes[2].AbsoluteSize.Y)
        /math.max(0.1,scale.Scale)
    local y=height+16
    if math.abs(inventory.Position.Y.Offset-y)>0.5 then inventory.Position=UDim2.fromOffset(0,y) end
end
for _,box in ipairs(informationBoxes) do
    connections[#connections+1]=box:GetPropertyChangedSignal("AbsoluteSize"):Connect(repositionInventory)
end

-- ============================================================================
-- [UI-STATS] RENDER ONLY — số liệu/baseline/rate do ST-* trong event 1.lua cung cấp.
local function formatNumber(value)
    if type(value)~="number" then return "Wait..." end
    local sign=value<0 and "-" or ""
    local n=math.abs(value)
    if n>=1e15 then return sign..string.format("%.2e",n):gsub("e%+","e") end
    for _,unit in ipairs({{1e12,"T"},{1e9,"B"},{1e6,"M"},{1e3,"K"}}) do
        if n>=unit[1] then
            local s=string.format("%.2f",n/unit[1]):gsub("0+$",""):gsub("%.$","")
            return sign..s..unit[2]
        end
    end
    local s=string.format("%.2f",n):gsub("0+$",""):gsub("%.$","")
    return sign..s
end
local function growthText(value)
    if value==nil then return "" end
    if value==0 then return " | 0/h" end
    local color=value>0 and "#51A932" or "#D25252"
    local arrow=value>0 and "↑ " or "↓ "
    return ' | <font color="'..color..'">'..arrow..formatNumber(math.abs(value))..'/h</font>'
end
local function setText(label,value)
    if label.Text~=value then label.Text=value end
end
-- [UI-STATS-INFO1] — trái: thông tin chung; phải: event.
local function renderInfo1(data)
    local left,right=informationLabels[1],informationLabels[2]
    setText(left[1],"Diamonds: "..formatNumber(data.diamonds)..growthText(data.diamondRate))
    setText(left[2],"Pet slots: "..formatNumber(data.equipped).." / "..formatNumber(data.petSlots))
    setText(left[3],"Egg slots: "..formatNumber(data.eggSlots))
    local seconds=math.floor(data.elapsed or 0)
    setText(left[4],("Uptime: %02d:%02d:%02d"):format(math.floor(seconds/3600),math.floor(seconds/60)%60,seconds%60))
    if selectedMode=="rank" then return end
    setText(right[1],"Event coins: "..formatNumber(data.coins)..growthText(data.coinRate))
    setText(right[2],"Level: "..tostring(data.level or "X"))
    setText(right[8],"Upd: "..tostring(data.upgradeText or "X"))
end
-- [UI-STATS-INFO2] — pet/rate trái; booth/decor/points/rank phải.
local function boostTimerText(tiers)
    local parts={}
    for tier=1,2 do
        local seconds=tiers and tiers[tier]
        local timer="Wait..."
        if type(seconds)=="number" and seconds==seconds and seconds>=0 and seconds<math.huge then
            local n=math.floor(seconds)
            timer=n==0 and "Off" or string.format("%02d:%02d:%02d",math.floor(n/3600),math.floor(n/60)%60,n%60)
        end
        parts[tier]=tostring(tier)..": "..timer
    end
    return table.concat(parts," | ")
end
local function renderRankInfo(data)
 local rows=informationLabels[2]
 rows[1].TextSize=30
 rows[8].TextSize=20
 rows[9].TextColor3=Color3.fromRGB(69,70,76)
 rows[10].TextColor3=Color3.fromRGB(35,125,235)
 rows[10].Visible=true
 if not data then
  for index=1,10 do setText(rows[index],"Wait...") end
  return
 end
 setText(rows[1],"Rank "..tostring(data.rank))
 setText(rows[2],"Stars: "..formatNumber(data.current).." / "..formatNumber(data.required)
  ..(data.remaining and " ("..formatNumber(data.remaining).." left)" or ""))
 setText(rows[3],"Rebirth: "..tostring(data.rebirths or 0)
  ..(data.nextRebirth and (" → "..data.nextRebirth.." · Area "..tostring(data.rebirthArea)) or " · Max")
  ..(data.selectedMastery and ("\nMastery: "..data.selectedMastery.." Lv."..tostring(data.masteryLevel or "—")) or "")
  ..(data.masteryStatus and ("\n"..data.masteryStatus) or ""))
 for stars=1,4 do
  local quest=data.quests[stars]
  setText(rows[stars+3],quest and (tostring(stars).."★ "..quest.title.." · "..formatNumber(quest.current).." / "..formatNumber(quest.target)) or (tostring(stars).."★ —"))
 end
 setText(rows[8],"Stars earned: "..formatNumber(data.totalStars))
 setText(rows[9],"Stars / 5 min: "..(data.starsPer5 and formatNumber(data.starsPer5) or "Wait..."))
 local eta="Wait..."
 if data.eta then
  local n=math.max(0,math.ceil(data.eta))
  eta=string.format("%02d:%02d:%02d",math.floor(n/3600),math.floor(n/60)%60,n%60)
 end
 setText(rows[10],data.maxRank and "Max rank" or ("ETA Rank "..tostring(data.targetRank)..": "..eta))
end
local function renderInfo2(data)
    local left,right=informationLabels[1],informationLabels[2]
    for index,kind in ipairs({"Huge","Titanic","Gargantuan"}) do
        setText(left[index+4],kind..": "..string.format("%.0f",data.counts[kind] or 0)..growthText(data.rates[kind]))
    end
    setText(left[8],"Eggs/h: "..(data.eggRate~=nil and formatNumber(data.eggRate) or "Wait..."))
    if selectedMode=="rank" then
        renderRankInfo(rankFeatures.RankStatistics.Read())
        return
    end
    right[1].TextSize=20;right[8].TextSize=15
    right[9].TextColor3=Color3.fromRGB(69,70,76);right[10].TextColor3=Color3.fromRGB(69,70,76);right[10].Visible=true
    local count=data.boothCount~=nil and tostring(data.boothCount) or "—"
    local capacity=data.boothCapacity~=nil and tostring(data.boothCapacity) or "?"
    setText(right[3],"Booth boxes: "..count.." / "..capacity)
    setText(right[4],"Decor: "..(data.decorPercent~=nil and formatNumber(data.decorPercent).."%" or "—"))
    setText(right[5],"Points: "..(data.points~=nil and formatNumber(data.points) or "—")..growthText(data.pointRate))
    setText(right[6],"Clan points: "..(data.clanPoints~=nil and formatNumber(data.clanPoints) or "—")..growthText(data.clanRate))
    local rank=data.rank and (data.rank>0 and "#"..tostring(data.rank) or "Unranked") or "Wait..."
    setText(right[7],"Rank: "..rank..growthText(data.rankRate and -data.rankRate))
    local timers=data.boostTimers or {}
    setText(right[9],"Customer boost: "..boostTimerText(timers.CustomerRarity))
    setText(right[10],"Box boost: "..boostTimerText(timers.BoxDrops))
end
-- [UI-STATS-PETS] — thẻ theo key, chỉ sửa/chèn/xóa phần đã đổi.
local cards={}
local previousSignature
local textService=game:GetService("TextService")
local function renderInventory(data)
    if data.signature==previousSignature then return end
    local present={}
    local maxNameHeight=38
    -- Không dồn cả kho vào một frame, kể cả danh sách dưới32thẻ.
    -- Mỗi lô tối đa3thẻ hoặc khoảng1.5ms; một thẻ đơn lẻ không thể ngắt giữa chừng.
    local batchStarted,batchCount=os.clock(),0
    local function yieldBatch()
        if batchCount>=3 or os.clock()-batchStarted>=0.0015 then
            task.wait()
            batchStarted,batchCount=os.clock(),0
        end
        return controller.stopped
    end
    for index,row in ipairs(data.rows) do
        if yieldBatch() then return end
        present[row.key]=true
        local card=cards[row.key]
        if not card then
            local box=group(petList,"Pet",0,0,160,122)
            local image=Instance.new("ImageLabel")
            image.Name="Icon"
            image.BackgroundTransparency=1
            image.AnchorPoint=Vector2.new(0.5,0)
            image.Position=UDim2.new(0.5,0,0,3)
            image.Size=UDim2.fromOffset(68,68)
            image.ScaleType=Enum.ScaleType.Fit
            image.Parent=box
            local title=text(box,"",6,76,148,38,true)
            title.Name="FullName"
            title.Size=UDim2.new(1,-12,0,38)
            title.TextScaled=false
            title.TextSize=16
            title.TextWrapped=true
            title.TextXAlignment=Enum.TextXAlignment.Center
            title.TextYAlignment=Enum.TextYAlignment.Top
            local amount=text(box,"",0,2,76,22,true)
            amount.Name="Quantity"
            amount.AnchorPoint=Vector2.new(1,0)
            amount.Position=UDim2.new(1,-3,0,2)
            amount.TextScaled=false
            amount.TextSize=15
            amount.TextXAlignment=Enum.TextXAlignment.Right
            amount.ZIndex=8
            card={box=box,image=image,title=title,amount=amount,nameHeight=38}
            cards[row.key]=card
        end
        card.box.LayoutOrder=index
        if card.image.Image~=row.icon then card.image.Image=row.icon end
        if card.title.Text~=row.name then
            card.title.Text=row.name
            local bounds=textService:GetTextSize(row.name,16,card.title.Font,Vector2.new(148,10000))
            card.nameHeight=math.max(38,math.ceil(bounds.Y)+6)
            card.title.Size=UDim2.new(1,-12,0,card.nameHeight)
        end
        maxNameHeight=math.max(maxNameHeight,card.nameHeight)
        setText(card.amount,"×"..string.format("%.0f",row.amount))
        batchCount+=1
    end
    for key,card in pairs(cards) do
        if not present[key] then
            if yieldBatch() then return end
            card.box:Destroy();cards[key]=nil
            batchCount+=1
        end
    end
    petGrid.CellSize=UDim2.new(0.25,-12,0,84+maxNameHeight)
    hint.Visible=#data.rows==0
    hint.Text="No matching pets"
    previousSignature=data.signature
end
-- [UI-STATS-WORKER] — một worker hiển thị, hủy qua lifecycle UI khi đóng/reload.
local function startStatistics()
    if statsJob then return end
    local statistics=features.Statistics
    local lastErrors={}
    local function update(key,reader,render)
        local ok,value=pcall(reader)
        if ok and value and not controller.stopped then ok,value=pcall(render,value) end
        if not ok then
            local problem=tostring(value)
            if lastErrors[key]~=problem then
                lastErrors[key]=problem
                warn("[Duy Duy / "..key.."] "..problem)
            end
        else lastErrors[key]=nil end
    end
    statsJob=task.defer(function()
        while not controller.stopped do
            if gui.Enabled then
                update("Info1",statistics.ReadInfo1,renderInfo1)
                update("Info2",statistics.ReadInfo2,renderInfo2)
                update("Inventory",statistics.ReadInventory,renderInventory)
            end
            task.wait(1)
        end
    end)
end

-- 4. HÀM TẠO CONTROL — UI và script ngoài cùng đi qua registry.
-- [UI-13] CONTROL HELPERS — tạo nút, đăng ký flag, nối callback sang event
local function createToggle(id,caption)
    local feature = assert(features[id],"Missing feature: "..id)
    assert(type(feature.duy)=="function","Feature has no duy: "..id)
    local order = #list:GetChildren()
    local slot = group(list,id,0,0,338,66)
    slot.LayoutOrder = order
    local label = text(slot,caption,4,19,178,28,true)
    label.Size = UDim2.new(1,-164,0,28)
    label.TextXAlignment = Enum.TextXAlignment.Left
    local controlButton, controlLabel = button(slot,redTemplate,"Toggle","Off",190,4,140,58)
    controlButton.AnchorPoint = Vector2.new(1,0)
    controlButton.Position = UDim2.new(1,-6,0,4)
    local control = {value=false}
    function control:Set(value,_silent)
        assert(type(value)=="boolean","Toggle value must be true/false")
        self.value = value
        controlLabel.Text = value and "ON" or "Off"
        gradientFrom(value and greenTemplate or redTemplate,controlButton)
    end
    registry:Register(id,"toggle",control,function(on)
        if id=="AutoRank" then
            if on then
                for _,entry in ipairs(registry:List()) do
                    if entry.id:match("^EventStore") and entry.type=="toggle" and registry:Get(entry.id) then registry:Set(entry.id,false) end
                end
            end
            settings.SetRankMode(on)
        elseif on and id:match("^EventStore") and rankFeatures and rankFeatures.IsEnabled() then
            registry:Set("AutoRank",false)
        end
        feature.duy(on,features)
    end,
        {name=caption,tab="Functions"})
    registered[#registered+1] = id
    connections[#connections+1] = controlButton.Activated:Connect(function()
        registry:Set(id,not control.value)
    end)
end
-- [UI-MASTERY] Dropdown native style, có cuộn; không tự chọn mục đầu để tiêu lọ.
local function createMasteryDropdown()
 local feature=rankFeatures.RankMastery99
 local options=feature.getOptions()
 local slot=group(list,"RankMastery99",0,0,338,66)
 slot.LayoutOrder=#list:GetChildren()
 local caption=text(slot,"Mastery 99",4,19,170,28,true)
 caption.TextXAlignment=Enum.TextXAlignment.Left
 local selectButton,selectLabel=button(slot,greenTemplate,"Selection","Choose...",190,4,140,58)
 selectButton.AnchorPoint=Vector2.new(1,0);selectButton.Position=UDim2.new(1,-6,0,4)
 local picker=frame(panel,"MasteryPicker",0,0,520,380,false,3)
 picker.AnchorPoint=Vector2.new(0.5,0.5);picker.Position=UDim2.fromScale(0.5,0.5)
 picker.Visible=false;picker.ZIndex=50
 text(picker,"Use Ultra Potion on",16,12,420,30,true)
 local close=button(picker,redTemplate,"Back","×",460,8,48,40)
 connections[#connections+1]=close.Activated:Connect(function()picker.Visible=false end)
 local choices=Instance.new("ScrollingFrame")
 choices.Name="Choices";choices.BackgroundTransparency=1;choices.BorderSizePixel=0
 choices.Position=UDim2.fromOffset(12,56);choices.Size=UDim2.new(1,-24,1,-68)
 choices.CanvasSize=UDim2.new();choices.AutomaticCanvasSize=Enum.AutomaticSize.Y
 choices.ScrollBarThickness=5;choices.Parent=picker
 local layout=Instance.new("UIListLayout");layout.Padding=UDim.new(0,6);layout.SortOrder=Enum.SortOrder.LayoutOrder;layout.Parent=choices
 local control={value={options[1]},options=options,multiSelect=false}
 function control:Set(value)
  local item=type(value)=="table" and value[1] or value
  assert(table.find(options,item),"Unknown mastery: "..tostring(item))
  self.value={item};selectLabel.Text=item=="Choose mastery..." and "Choose..." or item
 end
 registry:Register("RankMastery99","dropdown",control,feature.setSelection,{name="Use Ultra Mastery Potion on",tab="Rank"})
 registered[#registered+1]="RankMastery99"
 for index,option in ipairs(options) do
  local choose=button(choices,greenTemplate,"Option"..index,option,0,0,476,36)
  choose.LayoutOrder=index
  connections[#connections+1]=choose.Activated:Connect(function()registry:Set("RankMastery99",option);picker.Visible=false end)
 end
 connections[#connections+1]=selectButton.Activated:Connect(function()picker.Visible=not picker.Visible end)
end
-- BACKGROUND SETTINGS: API qua registry, không tạo nút.
local function registerBackground(id,feature)
 local control={value=false}
 function control:Set(value) assert(type(value)=="boolean");self.value=value end
 registry:Register(id,"toggle",control,function(on) feature.duy(on,features) end,
  {name=id,tab="Background"})
 registered[#registered+1]=id
end
-- [UI-14] STARTUP CONFIG — gộp saved/launcher trước khi kích hoạt nút
local function finish()
    -- Chụp baseline trước khi áp cấu hình bật tính năng.
    local captured, captureProblem=pcall(features.Statistics.Start)
    if not captured then warn("[Duy Duy / Statistics] "..tostring(captureProblem)) end
    -- Chỉ áp cấu hình sau khi đã tạo hết control, và đã hợp nhất override.
    local known, merged = {}, {}
    for id,value in pairs(settings.Defaults) do merged[id]=value end
    for _,entry in ipairs(registry:List()) do
        known[entry.id] = entry.type
        local value = savedControls[entry.id]
        if entry.type~="button" and value~=nil then
            if entry.type~="toggle" or type(value)=="boolean" then merged[entry.id]=value end
        end
    end
    local ok, problem = pcall(function()
        for _,key in ipairs({"controls","toggles","flags"}) do
            local values = launchConfig[key]
            if values~=nil then
                assert(type(values)=="table",key.." must be a table")
                for id,value in pairs(values) do
                    if id=="AutoFarm" or oppositeModeControl(id) then continue end -- Nút đã bỏ, tương thích launcher cũ.
                    assert(known[id] and known[id]~="button","Unknown config flag: "..tostring(id))
                    merged[id] = value
                end
            end
        end
        if selectedMode=="rank" and launchConfig.mastery99~=nil then merged.RankMastery99=launchConfig.mastery99 end
        -- Hợp nhất chế độ trước khi bật worker: không thoáng vào event khi mở Auto Rank.
        if merged.AutoRank==true then
            for _,entry in ipairs(registry:List()) do
                if entry.id:match("^EventStore") and entry.type=="toggle" then merged[entry.id]=false end
            end
        end
        registry:Apply(merged)
        local actions={}
        for _,action in ipairs(launchConfig.actions or {}) do
            if type(action)~="table" or (action.set or action.press)~="AutoFarm" and (action.set or action.press)~="CloseUI" and not oppositeModeControl(action.set or action.press) then
                actions[#actions+1]=action
            end
        end
        registry:Run(actions)
    end)
    if not ok then stop(); error(problem) end
    if controller.stopped then return controller end
    restoring = false
    registry.ready = true
    gui.Parent = pg
    resize()
    saveNow()
    startStatistics()
    return controller
end

-- 5. KHAI BÁO CONTROL — thêm/sửa nút thường xuyên tại cuối file.
-- ============================================================================
-- [UI-15] EDIT HERE: KHAI BÁO NÚT — logic cùng tên đặt trong event 1.lua
-- BACKGROUND: không có nút; tải độc lập từ repo này.
local settingSource=state and state.settingSource or game:HttpGet(RAW_BASE.."setting.lua")
settingSource=normalizeModuleSource(settingSource)
assert(type(settingSource)=="string" and settingSource:find("%S"),"setting.lua is empty")
assert(not settingSource:match("^404") and not settingSource:match("^<"),
 "Cannot download setting.lua: GitHub returned an error page")
local settingChunk,settingProblem=loadstring(settingSource,"@duyvip209/setting.lua")
assert(settingChunk,settingProblem)
settings=settingChunk()
assert(type(settings)=="table" and type(settings.Configure)=="function"
 and type(settings.Stop)=="function" and type(settings.Defaults)=="table",
 "setting.lua must return Configure, Stop and Defaults")
assert(type(settings.SetRankMode)=="function","Update setting.lua: Auto Rank mode support is required")
local background=settings.Configure(launchConfig,gui)
for id,feature in pairs(background) do features[id]=feature end
for id in pairs(settings.Defaults) do
 features[id]=assert(background[id],"Missing background feature: "..id)
 registerBackground(id,features[id])
end
features.EventStoreSettings.configure(launchConfig.eventStore)
-- RANK MODULE: chỉ tải khi dùng chế độ rank.
if selectedMode=="rank" then
local rankSource=normalizeModuleSource(state and state.rankSource or game:HttpGet(RAW_BASE.."rank.lua"))
assert(type(rankSource)=="string" and rankSource:find("%S") and not rankSource:match("^404") and not rankSource:match("^<"),
 "Cannot load rank.lua; upload rank1.lua as rank.lua in this repository")
local rankChunk,rankProblem=loadstring(rankSource,"@duyvip209/rank.lua")
assert(rankChunk,rankProblem)
rankFeatures=rankChunk(scriptStartedAt)
assert(type(rankFeatures)=="table" and type(rankFeatures.Stop)=="function" and rankFeatures.AutoRank and rankFeatures.RankStatistics,"Invalid rank.lua module")
rankFeatures.RankStatistics.Configure(launchConfig.rankTarget)
features.AutoRank=rankFeatures.AutoRank
features.AutoRebirth=rankFeatures.AutoRebirth
end
-- EVENT STORE
if selectedMode=="event" then
createToggle("EventStoreFastFarm","Event Fast Farm")
createToggle("EventStoreAutoRegister","Auto Upgrade Register")
createToggle("EventStoreAutoLevel","Auto Upgrade House")
createToggle("EventStoreAutoDecor","Auto Place Best Decor")
createToggle("EventStoreAutoStock","Auto Stock Booth")
createToggle("EventStoreAutoGift","Auto Open Event Gift")
createToggle("EventStoreAutoBoost","Auto Use Event Boost")
createToggle("EventStoreAutoMerchant","Auto Buy Decor")
createToggle("EventStoreAutoCombine","Auto Combine Boxes")
createToggle("EventStoreOptimize","Optimize Event")
end


-- RANK: đặt cuối để Auto Rank được ưu tiên nếu launcher bật cả event và rank.
if selectedMode=="rank" then
createToggle("AutoRank","Auto Rank")
createToggle("AutoRebirth","Auto Rebirth")
createMasteryDropdown()
end

-- Hoàn tất: đọc config đã lưu, áp launcher, hiện giao diện và tự lưu.
return finish()
end

-- [UI-16] BOOTSTRAP GUARD — lỗi khởi tạo phải dọn bản chưa hoàn tất
local built, result = pcall(buildUI)
if not built then stop(); error(result) end
return result

