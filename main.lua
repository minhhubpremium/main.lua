--=========================================================--
--      MInh HUB-BLOXFRUITS | BLOX FRUITS (MINH HUB MENU)       --
--=========================================================--
-- =========================================================
-- ỔN ĐỊNH: chống chạy trùng + vòng lặp tự hồi phục khi gặp lỗi
--  * Chạy script lần 2 khi bản cũ còn sống -> bỏ qua (tránh 2 vòng farm cùng lúc, spam remote).
--    Muốn ép chạy lại: đặt _G.MinhHubForce = true trước khi execute (hoặc rejoin).
--  * _G.MHSpawn = task.spawn có bắt lỗi: vòng lặp bị lỗi nil/remote sẽ tự chạy lại sau 2s
--    (tối đa 5 lần liên tiếp; chạy ổn định >10s thì đếm lại từ đầu) thay vì chết im lặng.
-- =========================================================
if _G.MinhHubAlive and (tick() - _G.MinhHubAlive) < 4 and not _G.MinhHubForce then
    warn("[Minh Hub] Script đang chạy rồi — bỏ qua lần execute thứ 2 (đặt _G.MinhHubForce=true để ép chạy lại).")
    do return end
end
_G.MinhHubForce = nil
_G.MHGen = (_G.MHGen or 0) + 1
do
    local gen = _G.MHGen
    local startT = tick()
    _G.MinhHubAlive = tick()
    local realSpawn = task.spawn
    local realWait = task.wait
    realSpawn(function()
        while _G.MHGen == gen do
            -- trước khi load xong: giữ "sống" tối đa 60s (nếu script chết giữa chừng thì cho phép chạy lại)
            if _G.MinhHubReady or (tick() - startT) < 60 then _G.MinhHubAlive = tick() end
            realWait(1)
        end
    end)
    _G.MHSpawn = function(fn, ...)
        local args = table.pack(...)
        return realSpawn(function()
            local fails = 0
            while _G.MHGen == gen do
                local t0 = tick()
                local ok, err = pcall(fn, table.unpack(args, 1, args.n))
                if ok then return end
                if tick() - t0 > 10 then fails = 0 end
                fails = fails + 1
                warn("[Minh Hub] Luồng bị lỗi (" .. fails .. "/5): " .. tostring(err))
                if fails >= 5 then return end
                realWait(math.min(2 ^ (fails - 1), 8))  -- chờ 1s, 2s, 4s, 8s: lỗi thoáng qua phục hồi nhanh, lỗi dai không spam
            end
        end)
    end
end

local Players              = game:GetService("Players")
local RunService           = game:GetService("RunService")
local UserInputService     = game:GetService("UserInputService")
local ReplicatedStorage    = game:GetService("ReplicatedStorage")


-- Cờ báo script đã chạy xong (cơ chế chống chạy trùng ở đầu file dùng cờ này).
_G.MinhHubReady = false
-- =========================================================
-- BỘ BAY ỔN ĐỊNH (thay thế Tween CFrame của HumanoidRootPart)
-- Mọi chỗ gọi TweenService:Create(HumanoidRootPart, ..., {CFrame = ...}) giờ đều đi qua bộ bay này:
--  * Bay theo từng frame (Heartbeat), tốc độ ĐỀU = khoảng cách / thời gian (= flySpeed)
--  * Triệt tiêu vận tốc + tắt va chạm mỗi frame -> không rơi, không kẹt tường
--  * Server kéo nhân vật lệch > 40 studs thì lấy vị trí thật làm gốc rồi bay tiếp
--  * Tween UI (GUI) vẫn dùng TweenService thật như cũ
-- =========================================================
_G.__FlyN = 0
local Q -- forward declaration: shared Sea 3 portal controller is initialized below
local TweenService
do
    local Real = game:GetService("TweenService")

    local function newFlyTween(hrp, info, props)
        local goalCF = props.CFrame
        local self = { PlaybackState = Enum.PlaybackState.Begin }
        local handlers = {}
        local conn
        local counted = false

        self.Completed = {
            Connect = function(_, fn)
                table.insert(handlers, fn)
                return { Disconnect = function() end }
            end,
        }

        local function finish(state)
            if conn then
                conn:Disconnect()
                conn = nil
            end
            if counted then
                counted = false
                _G.__FlyN = math.max(0, (_G.__FlyN or 0) - 1)
            end
            self.PlaybackState = state
            for _, fn in ipairs(handlers) do _G.MHSpawn(fn, state) end
        end

        function self:Cancel()
            if self.PlaybackState == Enum.PlaybackState.Playing then
                finish(Enum.PlaybackState.Cancelled)
            end
        end
        function self:Pause() self:Cancel() end
        function self:Destroy() self:Cancel() end

        function self:Play()
            if self.PlaybackState == Enum.PlaybackState.Playing then return end
            self.PlaybackState = Enum.PlaybackState.Playing
            _G.__FlyN = (_G.__FlyN or 0) + 1
            counted = true

            local pos = hrp.Position
            local dist0 = (goalCF.Position - pos).Magnitude
            local speed = math.clamp(dist0 / math.max(info.Time, 0.05), 40, 600)

            -- Shared route hook: Auto Level/Bones/Cake/Boss/Material/Chest,
            -- Pirate Raid and melee movement all use this same tween layer.
            -- The controller only returns a route when the current and target islands
            -- are connected by a portal that has been found and appears active.
            local portalAPI = Q and Q.ThirdSeaPortals
            if portalAPI and not _G.__MHThirdSeaPortalBypass then
                local okPlan, plan = pcall(function()
                    return portalAPI.makePlan(hrp.Position, goalCF.Position)
                end)
                if okPlan and plan then
                    self.__MHPortalRouted = true -- cho bộ chờ bên ngoài thêm thời gian cho tuyến 2 cổng
                    _G.MHSpawn(function()
                        local okRoute, reached = pcall(function()
                            return portalAPI.execute(hrp, goalCF, speed, function()
                                return self.PlaybackState == Enum.PlaybackState.Playing
                            end, plan)
                        end)
                        self.__MHPortalRouted = false
                        if self.PlaybackState == Enum.PlaybackState.Playing then
                            finish(okRoute and reached == true and Enum.PlaybackState.Completed or Enum.PlaybackState.Cancelled)
                        end
                    end)
                    return
                end
            end

            conn = RunService.Heartbeat:Connect(function(dt)
                if not hrp.Parent then finish(Enum.PlaybackState.Cancelled) return end
                dt = math.min(dt, 0.1)

                local actual = hrp.Position
                if (actual - pos).Magnitude > 40 then pos = actual end

                local delta = goalCF.Position - pos
                local d = delta.Magnitude
                local step = speed * dt

                if d <= step then
                    hrp.CFrame = goalCF
                    hrp.AssemblyLinearVelocity = Vector3.zero
                    hrp.AssemblyAngularVelocity = Vector3.zero
                    finish(Enum.PlaybackState.Completed)
                    return
                end

                pos = pos + delta.Unit * step
                hrp.CFrame = (goalCF - goalCF.Position) + pos
                hrp.AssemblyLinearVelocity = Vector3.zero
                hrp.AssemblyAngularVelocity = Vector3.zero

                local ch = hrp.Parent
                if ch then
                    for _, part in ipairs(ch:GetChildren()) do
                        if part:IsA("BasePart") and part.CanCollide then part.CanCollide = false end
                    end
                end
            end)
        end

        return self
    end

    TweenService = setmetatable({}, {
        __index = function(_, k)
            if k == "Create" then
                return function(_, inst, info, props)
                    if typeof(inst) == "Instance" and inst.Name == "HumanoidRootPart" and inst:IsA("BasePart")
                        and type(props) == "table" and next(props) == "CFrame" and next(props, "CFrame") == nil then
                        return newFlyTween(inst, info, props)
                    end
                    return Real:Create(inst, info, props)
                end
            end
            local v = Real[k]
            if type(v) == "function" then
                return function(_, ...) return v(Real, ...) end
            end
            return v
        end,
    })
end

-- Dùng pcall để tránh crash nếu executor không hỗ trợ các dịch vụ ảo hóa
local okVIM, VirtualInputManager = pcall(function() return game:GetService("VirtualInputManager") end)
local okVU, VirtualUser          = pcall(function() return game:GetService("VirtualUser") end)

local LocalPlayer = Players.LocalPlayer
if not LocalPlayer then
    Players:GetPropertyChangedSignal("LocalPlayer"):Wait()
    LocalPlayer = Players.LocalPlayer
end

-- =========================================================
-- LƯU CÀI ĐẶT (bền qua server hop): _G bị xoá khi đổi server nên cài đặt phe /
-- Cài đặt chọn phe được ghi vào file MinhHub_Settings.json (writefile/readfile).
-- Mặc định: TỰ ĐỘNG VÀO PHE = BẬT (Hải tặc).
-- =========================================================
do
    local HttpService = game:GetService("HttpService")
    local SETTINGS_FILE = "MinhHub_Settings.json"
    local data = {}
    pcall(function()
        if type(isfile) == "function" and type(readfile) == "function" and isfile(SETTINGS_FILE) then
            local decoded = HttpService:JSONDecode(readfile(SETTINGS_FILE))
            if type(decoded) == "table" then data = decoded end
        end
    end)
    local store = {data = data}
    function store.save()
        pcall(function()
            if type(writefile) == "function" then
                writefile(SETTINGS_FILE, HttpService:JSONEncode(store.data))
            end
        end)
    end
    _G.MinhHubSettings = store

    -- File thắng _G (vì _G ở server mới chỉ có giá trị cũ do bootstrap truyền sang)
    if data.autoTeam ~= nil then _G.MinhHubAutoSelectTeam = (data.autoTeam == true) end
    if data.team == "Marines" or data.team == "Pirates" then _G.MinhHubSelectedTeam = data.team end
    -- Mặc định lần đầu chạy: bật tự động chọn phe
    if _G.MinhHubAutoSelectTeam == nil then _G.MinhHubAutoSelectTeam = true end
    if _G.MinhHubSelectedTeam == nil then _G.MinhHubSelectedTeam = "Pirates" end
end

-- =========================================================

-- HÀM LẤY LEVEL AN TOÀN
local function getLevel()
    local data = LocalPlayer:FindFirstChild("Data")
    if data and data:FindFirstChild("Level") then
        return data.Level.Value
    end
    return 1
end

-- KIỂM TRA & XÁC ĐỊNH SEA (WORLD 1, 2, 3) + AUTO FALLBACK
local placeId = game.PlaceId
-- Hỗ trợ cả PlaceId Sea cũ và các PlaceId phụ do người dùng cung cấp.
local World1  = (placeId == 2753915549 or placeId == 85211729168715)
local World2  = (placeId == 4442272183 or placeId == 79091703265657)
local World3  = (placeId == 7449423635 or placeId == 100117331123089)

if not (World1 or World2 or World3) then
    local lvl = getLevel()
    if lvl < 700 then
        World1 = true
    elseif lvl < 1500 then
        World2 = true
    else
        World3 = true
    end
end

-- XỬ LÝ RESET TRẠNG THÁI KHI NHÂN VẬT CHẾT / HỒI SINH
local currentFlyTween = nil
local targetEnemy     = nil
local currentMoveTween = nil
-- CẤU HÌNH & TRẠNG THÁI
local autoAfkEnabled          = true
local autoFarmEnabled         = false
local autoQuestEnabled        = true  -- Tự động nhận Quest khi bật Auto Farm
local autoFarmMaterialEnabled = false
local fastAttackEnabled       = true
local maxAttackTargets        = 2     -- số quái Fast Attack đánh cùng lúc
local EH = {
    names = {"Diablo", "Urban", "Deandre"},
    status = "Disabled", lastReply = "-", progress = "?", lastKillAt = 0,
    hasChalice = false, hasFist = false, invAt = 0, invOk = false,
    statusLabel = nil, wasLive = false, questTakenAt = 0, cakeLeft = nil, startedAt = 0, rows = nil, hoverBoss = nil, holdPos = nil, hasQuest = false, flyBoss = nil,
}
local TY = {
    status = "Disabled", phase = "farm", kills = 0, sideKills = 0, side = 1, phaseAt = 0,
    vaseTry = {}, vases = {}, vaseAt = 0, hover = nil, goal = nil, hold = nil, curMob = nil,
    bossSeen = false, eyeLit = nil, eyeTotal = nil,
}
local FA = {
    playerEnabled = true,   -- Fast Attack cả người chơi (kết hợp với quái)
    maxPlayers    = 2,      -- số người chơi đánh cùng lúc (cộng thêm ngoài số quái)
    auto          = true,   -- Tự bật Fast Attack khi bắt đầu farm + tự đánh khi có mục tiêu trong tầm
    wasFarming    = false,
}
local autoHakiEnabled         = true  -- Auto Buso Haki
local autoObservationEnabled  = true  -- Auto Observation Haki / Instinct
local observationState        = { char = nil, on = false, lastTry = 0, tries = 0, attempts = 0, pressedE = false, busy = false }
local ensureObservation       -- khai báo trước để nút bật/tắt trong menu gọi được (định nghĩa ở dưới)
local autoRaceV3Enabled       = true
local autoRaceV4Enabled       = true

-- CẤU HÌNH RANDOM BONES & CẤT TRÁI
local autoRandomBonesEnabled  = false
local autoStoreFruitEnabled   = false
local autoRandomFruitEnabled  = false  -- Auto mua Random Fruit (Cousin)
local autoChestEnabled        = false  -- Auto Farm Chest

-- CẤU HÌNH BAY CAO

-- CẤU HÌNH DI CHUYỂN SUBMERGED ISLAND (SEA 3)
-- Tách riêng trạng thái vào đảo để Auto Level không bị kẹt ở Tiki Outpost.
local SUBMERGED_CENTER = Vector3.new(10000, -2050, 9800)
local SUBMERGED_ENTRY_POS = Vector3.new(10000, -2050, 9800)
local SUBMERGED_Y = -1400 -- mốc xác nhận đã xuống đủ sâu
local SUBMERGED_WORKER_POS = Vector3.new(-16246.041, 38.48, 1376.539) -- tọa độ dự phòng từ bản Auto Travel
local submergedTravelBusy = false
local submergedTravelLast = 0
local submergedTravelAttempts = 0

-- DANH SÁCH & NGUYÊN LIỆU AUTO FARM MATERIAL
local selectedMaterialTarget = ""
local currentMatPointIndex   = 1
local lastPointSwitchTime    = 0

-- BẢNG NGUYÊN LIỆU THEO TỪNG SEA (Sea 1 / Sea 2 / Sea 3)
-- mobs  = tên quái rớt nguyên liệu ở Sea đó (script tự tìm quái theo TÊN, không phụ thuộc toạ độ)
-- spots = toạ độ dự phòng, chỉ dùng khi không tìm thấy điểm hồi sinh quái trong map
local materialData = {
    ["Scrap Metal & Leather"] = {
        [1] = { mobs  = {"Pirate", "Brute"},
                spots = { Vector3.new(-1076.60, 27.30, 3960.73)} },
        [2] = { mobs  = {"Mercenary", "Marine Captain", "Swan Pirate"},
                spots = { Vector3.new(-2448.00, 73.00, -3210.00) } },
        [3] = { mobs  = {"Pirate Millionaire", "Pistol Billionaire"},
                spots = { Vector3.new(-290.00, 43.00, 5583.00) } },
    },
    ["Angel Wing"] = {
        [1] = { mobs  = {"God's Guard", "Shanda", "Royal Squad", "Royal Soldier", "Wysper"},
                spots = { Vector3.new(-4198.00, 1173.98, -366.06) } },
    },
    ["Fish Tail"] = {
        [1] = { mobs  = {"Fishman Warrior", "Fishman Commando"},
                spots = { Vector3.new(61163.85, 11.00, 1819.78) } },
        [3] = { mobs  = {"Fishman Raider", "Fishman Captain"},
                spots = { Vector3.new(-10356.67, 278.79, -8350.42) } },
    },
    ["Magma Ore"] = {
        [1] = { mobs  = {"Military Soldier", "Military Spy"},
                spots = { Vector3.new(-5231.00, 8.00, 8467.00) } },
        [2] = { mobs  = {"Lava Pirate", "Magma Ninja"},
                spots = { Vector3.new(-5091.50, 29.20, -4972.79), Vector3.new(-5787.18, 29.20, -5543.03) } },
    },
    ["Vampire Fang"] = {
        [2] = { mobs  = {"Vampire"},
                spots = { Vector3.new(-6017.76, 6.43, -1320.76) } },
    },
    ["Ectoplasm"] = {
        [2] = {
            -- Các NPC ở Cursed Ship (Sea 2) đều có thể rơi Ectoplasm.
            mobs = {"Ship Deckhand", "Ship Engineer", "Ship Steward", "Ship Officer", "Cursed Captain"},
            -- Điểm dự phòng trong Thuyền Ma nếu EnemySpawns chưa được tải.
            spots = {
                Vector3.new(921.12, 125.98, 33088.33), -- Ship Deckhand
                Vector3.new(919.48, 43.54, 32779.97),  -- Ship Engineer
                Vector3.new(943.85, 129.58, 33444.37), -- Ship Steward
                Vector3.new(1036.02, 181.43, 33315.73), -- Ship Officer
            },
        },
    },
    ["Radioactive Material"] = {
        [2] = { mobs  = {"Factory Staff", "Swan Pirate"},
                spots = { Vector3.new(295.00, 73.00, -56.00), Vector3.new(925.00, 125.00, 3280.00) } },
    },
    ["Mystic Droplet"] = {
        [2] = { mobs  = {"Sea Soldier", "Water Fighter"},
                spots = { Vector3.new(-3451.02, 238.88, -10537.89), Vector3.new(-3347.21, 27.00, -9835.69), Vector3.new(-2686.37, 27.00, -9786.82) } },
    },
    ["Dragon Scale"] = {
        [3] = { mobs  = {"Dragon Crew Warrior", "Dragon Crew Archer"},
                spots = { Vector3.new(5820.68, 1071.01, -71.86) } },
    },
    ["Conjured Cocoa"] = {
        [3] = { mobs  = {"Cocoa Warrior", "Chocolate Bar Battler"},
                spots = { Vector3.new(699.97, 0.50, -12611.47), Vector3.new(-12.14, 0.50, -12245.52) } },
    },
    ["Mini Tusk"] = {
        [3] = { mobs  = {"Mythological Pirate"},
                spots = { Vector3.new(-13571.01, 427.87, -6857.66) } },
    },
    ["Demonic Soul"] = {
        [3] = { mobs  = {"Demonic Soul"},
                spots = { Vector3.new(-9516.00, 142.00, 5535.00) } },
    },
}

-- CẤU HÌNH AUTO PICKUP FRUIT (nhặt Trái Ác Quỷ rơi trên map)
_G.AutoPickupFruit        = false
_G.FruitPickupBusy        = false     -- true khi đang bay đi nhặt (các vòng farm khác tạm dừng)
_G.FruitPickupDebug       = true      -- in log nhặt trái ra console
_G.FruitFlySpeed          = 300       -- tốc độ bay thẳng tới trái (studs/giây)
_G.FruitPickupMaxDistance = math.huge -- chỉ nhặt trái trong bán kính này (studs); mặc định: cả map

-- CẤU HÌNH AUTO FARM PIRATE RAID (hải tặc tấn công Castle on the Sea - chỉ có ở Sea 3)
_G.PirateRaidFarm      = false
_G.PirateRaidBusy      = false   -- true khi đang đánh hải tặc (các vòng farm khác tạm dừng)
_G.PirateRaidStatus    = "Disabled"
_G.PirateRaidRadius    = 900     -- bán kính (studs) quanh Castle on the Sea tính là quái của Pirate Raid
_G.PirateRaidSpeed     = 300     -- tốc độ bay thẳng tới hải tặc (studs/giây)
_G.PirateRaidAutoTravel = true   -- nghe thông báo "Pirates have been spotted..." rồi bay sẵn tới lâu đài
_G.PirateRaidDebug     = true
_G.MinhHubThirdSeaPortalStatus = "Chưa quét portal Sea 3" -- cập nhật trạng thái mở/khóa khi các chức năng cần di chuyển


local farmDistanceHeight    = 20
local flySpeed              = 190 -- tốc độ bay mặc định 190 studs/giây
_G.MHFarmType = (_G.MHFarmType == "Behind" or _G.MHFarmType == "Below") and _G.MHFarmType or "Above"
local selectedWeapon        = "Melee"
local weaponTypes           = {"Melee", "Sword", "Blox Fruit", "Gun"}
local selectedFarmTarget    = "Auto Level"
local selectedBossTarget    = ""

local toggleUpdateFuncs     = {}

-- HÀM BAY SMOOTH BẰNG TWEENSERVICE (đã sửa: có timeout, không treo vòng lặp)
local function cancelFarmTween()
    if currentFlyTween then pcall(function() currentFlyTween:Cancel() end); currentFlyTween = nil end
end

-- keepGoing (tuỳ chọn): hàm trả về false thì dừng bay NGAY (vd khi người dùng tắt chức năng)
local function stopAllFlying()
    cancelFarmTween()
    if currentMoveTween then pcall(function() currentMoveTween:Cancel() end); currentMoveTween = nil end
    pcall(function()
        local hrp = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
        if hrp then
            hrp.AssemblyLinearVelocity  = Vector3.new(0, 0, 0)
            hrp.AssemblyAngularVelocity = Vector3.new(0, 0, 0)
        end
    end)
end

local function flyTo(targetCFrame, speed, keepGoing)
    local character = LocalPlayer.Character
    if not character or not character:FindFirstChild("HumanoidRootPart") then return end
    local hrp      = character.HumanoidRootPart
    local spd      = speed or flySpeed or 190
    local distance = (hrp.Position - targetCFrame.Position).Magnitude

    cancelFarmTween() -- tránh 2 tween tranh nhau điều khiển nhân vật
    if currentMoveTween then pcall(function() currentMoveTween:Cancel() end); currentMoveTween = nil end

    if distance > 10 then
        local duration = distance / spd
        local tw = TweenService:Create(hrp, TweenInfo.new(duration, Enum.EasingStyle.Linear), {CFrame = targetCFrame})
        currentMoveTween = tw
        tw:Play()
        local t0 = tick()
        -- chờ có giới hạn thời gian thay vì Completed:Wait() (dễ treo vĩnh viễn)
        local waitAllowance = tw.__MHPortalRouted and 30 or 1.5
        while tw.PlaybackState == Enum.PlaybackState.Playing and tick() - t0 < duration + waitAllowance do
            if keepGoing and not keepGoing() then break end
            task.wait()
        end
        if currentMoveTween == tw then currentMoveTween = nil end
        if tw.PlaybackState == Enum.PlaybackState.Playing then tw:Cancel() end
    else
        hrp.CFrame = targetCFrame
    end
end

-- HÀM TOPOS
-- ANTI-AFK
LocalPlayer.Idled:Connect(function()
    if autoAfkEnabled and okVU and VirtualUser then
        VirtualUser:Button2Down(Vector2.new(0, 0), workspace.CurrentCamera.CFrame)
        task.wait(1)
        VirtualUser:Button2Up(Vector2.new(0, 0), workspace.CurrentCamera.CFrame)
    end
end)

local HAUNTED_CASTLE_POS    = Vector3.new(-9516, 142, 5535)
local CAKE_ISLAND_POS       = Vector3.new(-2086, 70, -12245)
local CAKE_PRINCE_GATE_POS  = Vector3.new(-2157.34, 70.01, -12406.22)

-- DANH SÁCH BOSS THEO TỪNG SEA (menu chỉ hiện boss của Sea đang đứng)
local currentSeaIndex = World1 and 1 or (World2 and 2 or 3)

local seaBosses = {
    [1] = {
        "Gorilla King", "Chef", "Yeti", "Vice Admiral", "Greybeard", "Warden",
        "Magma Admiral", "Fishman Lord", "Wysper", "Thunder God", "Cyborg", "Saber Expert", "Mob Leader"
    },
    [2] = {
        "Diamond", "Jeremy", "Don Swan", "Smoke Admiral", "Awakened Ice Admiral", "Tide Keeper", "Cursed Captain"
    },
    [3] = {
        "Stone", "Hydra Leader", "Kilo Admiral", "Captain Elephant",
        "Beautiful Pirate", "Longma", "Cake Queen", "Cake Prince",
        "Tyrant of the Skies", "Dough King", "rip_indra", "Soul Reaper"
    },
}

-- Toạ độ DỰ PHÒNG. Script ưu tiên lấy điểm hồi sinh thật trong workspace._WorldOrigin.EnemySpawns,
-- chỉ dùng bảng này khi không tìm thấy.
local bossSpawnLocations = {
    -- Sea 1
    ["Gorilla King"]  = Vector3.new(-1275.58, -4.27, -602.08),
    ["Chef"]          = Vector3.new(-1067.30, 27.30, 3965.59),
    ["Yeti"]          = Vector3.new(1413.50, 97.39, -1570.60),
    ["Vice Admiral"]  = Vector3.new(-4855.60, 25.32, 4293.51),
    ["Greybeard"]     = Vector3.new(-4855.60, 25.32, 4293.51),
    ["Warden"]        = Vector3.new(5582.44, 4.18, 735.90),
    ["Magma Admiral"] = Vector3.new(-5706.93, 77.77, 8759.37),
    ["Fishman Lord"]  = Vector3.new(61352.11, 71.22, 940.53),
    ["Wysper"]        = Vector3.new(-6225.75, 5473.75, 1877.87),
    ["Thunder God"]   = Vector3.new(-7118.07, 5593.60, 321.77),
    ["Cyborg"]        = Vector3.new(6056.19, 76.09, 4780.08),
    ["Saber Expert"]  = Vector3.new(-1508.75, 39.37, 2.60),
    ["Mob Leader"]    = Vector3.new(-2838.58, 4.18, 5331.74),  -- ước lượng, ưu tiên điểm hồi sinh thật
    -- Sea 2
    ["Diamond"]              = Vector3.new(-1576.70, 198.60, -3060.00),
    ["Jeremy"]               = Vector3.new(2316.00, 449.00, 787.00),
    ["Don Swan"]             = Vector3.new(2286.00, 15.00, 863.00),
    ["Smoke Admiral"]        = Vector3.new(-5115.00, 24.00, -5338.00),
    ["Awakened Ice Admiral"] = Vector3.new(6473.00, 297.00, -6944.00),
    ["Tide Keeper"]          = Vector3.new(-3570.00, 123.00, -11555.00),
    -- Boss trong Thuyền Ma (script tự thoát/vào cổng qua Q.enterIfNeeded vì toạ độ nằm trong vùng thuyền)
    ["Cursed Captain"]       = Vector3.new(916.93, 181.09, 33422.00),
    -- Sea 3
    ["Stone"]             = Vector3.new(-1195.76, 105.13, 6916.22),
    ["Hydra Leader"]      = Vector3.new(5820.68, 1071.01, -71.86),
    ["Kilo Admiral"]      = Vector3.new(3060.55, 523.81, -7260.22),
    ["Captain Elephant"]  = Vector3.new(-13567.31, 361.72, -8435.70),
    ["Beautiful Pirate"]  = Vector3.new(5366.19, 22.30, -192.95),
    ["Longma"]            = Vector3.new(-10168.76, 374.80, -9528.21),
    ["Cake Queen"]        = Vector3.new(-710.61, 381.60, -11035.15),
    ["Cake Prince"]       = Vector3.new(-2157.34, 70.01, -12406.22),
    ["Dough King"]        = Vector3.new(-2157.34, 70.01, -12406.22),
    ["rip_indra"]         = Vector3.new(-5312.19, 424.01, -2625.07),
    ["Soul Reaper"]       = Vector3.new(-9520.92, 315.93, 6709.41),
     ["Tyrant of the Skies"]       = Vector3.new(-16356.70, 152.44, 1395.67),
}

-- Boss mặc định = boss đầu tiên của Sea hiện tại (tránh chuỗi rỗng khiến script đánh nhầm mọi quái)
if selectedBossTarget == "" or selectedBossTarget == nil then
    selectedBossTarget = (seaBosses[currentSeaIndex] or {})[1] or "None"
end

-- =========================================================--
--              HỆ THỐNG DỮ LIỆU AUTO QUEST                 --
-- =========================================================--
-- Dữ liệu quest đã được sửa lại đúng tên quest / tên quái / mốc level của game.
-- Mỗi dòng: {level tối thiểu, tên quest, số thứ tự quest, tên quái, vị trí NPC, vị trí quái}
-- (vị trí quái chỉ là dự phòng, script ưu tiên tìm điểm hồi sinh thật trong EnemySpawns)
local GetQuestData, GetQuestMobSpawn
do
    local V = Vector3.new
    local QUESTS = {
        [1] = {
            {1,   "BanditQuest1",   1, "Bandit",              V(1059.37, 15.45, 1550.42),     V(1045.96, 27.00, 1560.82)},
            {10,  "JungleQuest",    1, "Monkey",              V(-1685.68, 50.38, 174.81),     V(-1655.70, 18.39, 238.73)},
            {15,  "JungleQuest",    2, "Gorilla",             V(-1685.68, 50.38, 174.81),     V(-1129.88, 40.46, -525.42)},
            {30,  "BuggyQuest1",    1, "Pirate",              V(-1150.76, 17.61, 3859.29),     V(-1078.98, 27.30, 3962.04)},
            {40,  "BuggyQuest1",    2, "Brute",               V(-1150.76, 17.61, 3859.29),     V(-1053.61, 27.30, 4242.90)},
            {60,  "DesertQuest",    1, "Desert Bandit",       V(863.57, 6.21, 4453.27),       V(928.33, 5.90, 4513.31)},
            {75,  "DesertQuest",    2, "Desert Officer",      V(863.57, 6.21, 4453.27),       V(1561.47, 13.73, 4162.75)},
            {90,  "SnowQuest",      1, "Snow Bandit",         V(1396.68, 78.34, -1312.58),    V(1354.35, 87.27, -1393.95)},
            {100, "SnowQuest",      2, "Snowman",             V(1396.68, 78.34, -1312.58),    V(1148.34, 97.52, -1661.28)},
            {120, "MarineQuest2",   1, "Chief Petty Officer", V(-4701.63, 6.19, 4224.32), V(-4822.64, 4.18, 4098.37)},
            {150, "SkyQuest",       1, "Sky Bandit",          V(-5401.33, 415.73, -694.87),  V(-5118.66, 279.39, -1085.51)},
            {175, "SkyQuest",       2, "Dark Master",         V(-5401.33, 415.73, -694.87),  V(-5310.52, 501.51, -356.85)},
            {190, "PrisonerQuest",  1, "Prisoner",            V(5204.00, 24.55, 737.12),       V(5284.89, 19.55, 509.94)},
            {210, "PrisonerQuest",  2, "Dangerous Prisoner",  V(5204.00, 24.55, 737.12),      V(5286.47, 19.55, 959.17)},
            {250, "ColosseumQuest", 1, "Toga Warrior",        V(-1339.27, 17.48, -2926.53),    V(-1730.26, 12.21, -2715.77)},
            {275, "ColosseumQuest", 2, "Gladiator",           V(-1339.27, 17.48, -2926.53),    V(-1159.36, 12.21, -3222.02)},
            {300, "MagmaQuest",     1, "Military Soldier",    V(-5310.19, 23.47, 8485.85),    V(-5411.16, 11.08, 8454.29)},
            {325, "MagmaQuest",     2, "Military Spy",        V(-5310.19, 23.47, 8485.85),    V(-5952.57, 77.32, 8891.88)},
            {375, "FishmanQuest",   1, "Fishman Warrior",     V(61403.79, 29.94, 1630.02),    V(60833.39, 24.93, 1391.36)},
            {400, "FishmanQuest",   2, "Fishman Commando",    V(61403.79, 29.94, 1630.02),    V(61925.99, 24.93, 1346.67)},
            -- Sea 1 Skylands: tọa độ theo cấu hình Auto Level được cung cấp.
            {450, "SkyExp1Quest",   1, "God's Guard",         V(-4313.19, 1087.41, -561.19), V(-4244.48, 1095.64, -392.41)},
            {475, "SkyExp1Quest",   2, "Shanda",              V(-5954.92, 5474.16, 2087.68), V(-5959.89, 5469.16, 1846.12)},
            {525, "SkyExp2Quest",   1, "Royal Squad",         V(-7028.59, 5596.90, 1353.15), V(-6797.82, 5549.47, 1251.23)},
            {550, "SkyExp2Quest",   2, "Royal Soldier",       V(-7028.59, 5596.90, 1353.15), V(-7089.96, 5540.58, 841.68)},
            {625, "FountainQuest",  1, "Galley Pirate",       V(5260.69, 81.09, 4085.24),     V(5554.44, 71.13, 3822.57)},
            {650, "FountainQuest",  2, "Galley Captain",      V(5260.69, 81.09, 4085.24),     V(5665.51, 71.13, 4975.96)},
        },
        [2] = {
            {700,  "Area1Quest",        1, "Raider",            V(-427.57, 73.31, 1835.87),     V(-728.33, 52.78, 2345.77)},
            {725,  "Area1Quest",        2, "Mercenary",         V(-427.57, 73.31, 1835.87),     V(-1004.32, 80.16, 1424.62)},
            {775,  "Area2Quest",        1, "Swan Pirate",       V(635.61, 73.11, 917.81),       V(1068.66, 137.61, 1322.11)},
            {800,  "Area2Quest",        2, "Factory Staff",     V(635.61, 73.11, 917.81),       V(73.08, 81.86, -27.47)},
            {875,  "MarineQuest3",      1, "Marine Lieutenant", V(-2440.80, 71.71, -3216.07),   V(-2842.69, 72.99, -2901.71)},
            {900,  "MarineQuest3",      2, "Marine Captain",    V(-2440.80, 71.71, -3216.07),   V(-1814.12, 72.99, -3318.82)},
            {950,  "ZombieQuest",       1, "Zombie",            V(-5492.79, 48.51, -793.71),    V(-5622.03, 48.51, -728.75)},
            {1000, "ZombieQuest",       2, "Vampire",           V(-5492.79, 48.51, -793.71),    V(-6030.32, 6.43, -1313.56)},
            {1050, "SnowMountainQuest", 1, "Snow Trooper",      V(607.06, 401.45, -5370.56),    V(535.21, 432.74, -5484.92)},
            {1100, "SnowMountainQuest", 2, "Winter Warrior",    V(607.06, 401.45, -5370.56),    V(1234.45, 456.95, -5174.13)},
            {1125, "IceSideQuest",      1, "Lab Subordinate",   V(-6228.32, 86.85, -4854.02),   V(-5731.82, 81.85, -4421.21)},
            {1150, "IceSideQuest",      2, "Horned Warrior",    V(-6228.32, 86.85, -4854.02),   V(-6411.99, 29.21, -5750.64)},
            {1200, "FireSideQuest",     1, "Magma Ninja",       V(-5400.35, 34.20, -5366.21),   V(-5723.44, 29.20, -5458.18)},
            {1225, "FireSideQuest",     2, "Lava Pirate",       V(-5400.35, 34.20, -5366.21),   V(-5029.98, 29.20, -5008.79)},
            -- Sea 2: Cursed Ship; cổng vào được xử lý tập trung trong Q.enterIfNeeded.
            -- Level 1250: dùng Q.enterIfNeeded để bay tới cổng Graveyard (-6500.94, 87.60, -123.19), vào Thuyền Ma rồi farm Ship Deckhand.
            {1250, "ShipQuest1",        1, "Ship Deckhand",     V(1037.80, 125.09, 32911.60),   V(921.12, 125.98, 33088.33)},
            {1275, "ShipQuest1",        2, "Ship Engineer",     V(1037.80, 125.09, 32911.60),   V(919.48, 43.54, 32779.97)},
            {1300, "ShipQuest2",        1, "Ship Steward",      V(968.80, 125.09, 33244.13),    V(943.85, 129.58, 33444.37)},
            {1325, "ShipQuest2",        2, "Ship Officer",      V(968.80, 125.09, 33244.13),    V(1036.02, 181.43, 33315.73)},
            {1350, "FrostQuest",        1, "Arctic Warrior",    V(5667.66, 26.80, -6486.09),    V(5966.25, 62.97, -6179.38)},
            {1375, "FrostQuest",        2, "Snow Lurker",       V(5667.66, 26.80, -6486.09),    V(5407.07, 69.19, -6880.88)},
            {1450, "ForgottenQuest",    1, "Sea Soldier",       V(-3054.44, 235.54, -10142.82), V(-3028.22, 64.67, -9775.43)},
            {1475, "ForgottenQuest",    2, "Water Fighter",     V(-3054.44, 235.54, -10142.82), V(-3352.90, 285.02, -10534.84)},
        },
        [3] = {
            {1500, "PiratePortQuest",      1, "Pirate Millionaire",    V(-289.62, 43.82, 5579.92),      V(-435.69, 189.80, 5551.08)},
            {1525, "PiratePortQuest",      2, "Pistol Billionaire",    V(-289.62, 43.82, 5579.92),      V(-236.54, 217.47, 6006.08)},
            {1575, "AmazonQuest",          1, "Dragon Crew Warrior",   V(5832.83, 51.69, -1101.52),     V(6141.14, 51.35, -1340.74)},
            {1600, "AmazonQuest",          2, "Dragon Crew Archer",    V(5832.83, 51.69, -1101.52),     V(6616.42, 441.77, 446.05)},
            {1625, "AmazonQuest2",         1, "Female Islander",       V(5446.87, 601.62, 749.46),      V(4685.26, 735.81, 815.34)},
            {1650, "AmazonQuest2",         2, "Giant Islander",        V(5446.87, 601.62, 749.46),      V(4729.09, 590.44, -36.98)},
            {1700, "MarineTreeIsland",     1, "Marine Commodore",      V(2180.07, 28.73, -6740.06),     V(2286.00, 73.13, -7159.81)},
            {1725, "MarineTreeIsland",     2, "Marine Rear Admiral",   V(2180.07, 28.73, -6740.06),     V(3656.77, 160.52, -7001.60)},
            {1775, "DeepForestIsland3",    1, "Fishman Raider",        V(-10581.66, 330.87, -8761.19),  V(-10407.53, 331.76, -8368.52)},
            {1800, "DeepForestIsland3",    2, "Fishman Captain",       V(-10581.66, 330.87, -8761.19),  V(-10994.70, 352.38, -9002.11)},
            {1825, "DeepForestIsland",     1, "Forest Pirate",         V(-13234.04, 331.49, -7625.40),  V(-13274.48, 332.38, -7769.58)},
            {1850, "DeepForestIsland",     2, "Mythological Pirate",   V(-13234.04, 331.49, -7625.40),  V(-13680.61, 501.08, -6991.19)},
            {1900, "DeepForestIsland2",    1, "Jungle Pirate",         V(-12680.38, 389.97, -9902.02),  V(-12256.16, 331.74, -10485.84)},
            {1925, "DeepForestIsland2",    2, "Musketeer Pirate",      V(-12680.38, 389.97, -9902.02),  V(-13457.90, 391.55, -9859.18)},
            {1975, "HauntedQuest1",        1, "Reborn Skeleton",       V(-9479.22, 141.22, 5566.09),    V(-8763.72, 165.72, 6159.86)},
            {2000, "HauntedQuest1",        2, "Living Zombie",         V(-9479.22, 141.22, 5566.09),    V(-10144.13, 138.63, 5838.09)},
            {2025, "HauntedQuest2",        1, "Demonic Soul",          V(-9516.99, 172.02, 6078.47),    V(-9505.34, 172.10, 6158.99)},
            {2050, "HauntedQuest2",        2, "Posessed Mummy",        V(-9516.99, 172.02, 6078.47),    V(-9582.02, 6.25, 6205.48)},
            {2075, "NutQuest1",            1, "Peanut Scout",          V(-2104.39, 38.13, -10194.22),   V(-2143.24, 47.72, -10029.99)},
            {2100, "NutQuest1",            2, "Peanut President",      V(-2104.39, 38.13, -10194.22),   V(-1859.35, 38.10, -10422.43)},
            {2125, "IceCreamIslandQuest",  1, "Ice Cream Chef",        V(-820.65, 65.82, -10965.80),    V(-872.25, 65.82, -10919.96)},
            {2150, "IceCreamIslandQuest",  2, "Ice Cream Commander",   V(-820.65, 65.82, -10965.80),    V(-558.06, 112.05, -11290.77)},
            {2200, "CakeQuest1",           1, "Cookie Crafter",        V(-2021.32, 37.80, -12028.73),   V(-2374.14, 37.80, -12125.31)},
            {2225, "CakeQuest1",           2, "Cake Guard",            V(-2021.32, 37.80, -12028.73),   V(-1598.31, 43.77, -12244.58)},
            {2250, "CakeQuest2",           1, "Baking Staff",          V(-1927.92, 37.80, -12842.54),   V(-1887.80, 77.62, -12998.35)},
            {2275, "CakeQuest2",           2, "Head Baker",            V(-1927.92, 37.80, -12842.54),   V(-2216.19, 82.88, -12869.29)},
            {2300, "ChocQuest1",           1, "Cocoa Warrior",         V(233.22, 29.88, -12201.23),     V(-21.07, 80.57, -12352.39)},
            {2325, "ChocQuest1",           2, "Chocolate Bar Battler", V(233.22, 29.88, -12201.23),     V(582.59, 77.19, -12463.16)},
            {2350, "ChocQuest2",           1, "Sweet Thief",          V(150.51, 30.69, -12774.50),     V(165.19, 76.81, -12600.84)},
            {2375, "ChocQuest2",           2, "Candy Rebel",           V(150.51, 30.69, -12774.50),     V(134.87, 77.44, -12876.54)},
            {2400, "CandyQuest1",          1, "Candy Pirate",          V(-1149.33, 13.02, -14445.61),   V(-1310.50, 26.02, -14562.40)},
            {2425, "CandyQuest1",          2, "Snow Demon",            V(-1149.33, 13.02, -14445.61),   V(-880.20, 71.25, -14538.61)},
            {2450, "TikiQuest1",           1, "Isle Outlaw",           V(-16547.75, 61.14, -173.41),    V(-16442.81, 116.14, -264.46)},
            {2475, "TikiQuest1",           2, "Island Boy",            V(-16547.75, 61.14, -173.41),    V(-16901.27, 84.07, -192.89)},
            {2500, "TikiQuest2",           1, "Sun-kissed Warrior",    V(-16539.08, 55.69, 1051.57),    V(-16349.84, 92.07, 1106.46)},
            {2525, "TikiQuest2",           2, "Isle Champio",          V(-16539.08, 55.69, 1051.57),    V(-16672.07, 21.79, 1123.28)}, 
            {2550, "TikiQuest3",           1, "Serpent Hunter",       V(-16658.09, 110.27, 1579.21),    V(-16566.11, 107.05, 1329.61)},
            {2575, "TikiQuest3",           2, "Skull Slayer",         V(-16658.09, 110.27, 1579.21),    V(-16818.82, 71.27, 1635.02)},

            -- ================= SUBMERGED ISLAND =================
            -- 2600-2800: tự động đi qua Submarine Worker rồi farm dưới nước
            {2600, "SubmergedQuest1",     1, "Reef Bandit",             V(10778.875, -2087.724, 9265.184), V(11019.132, -2146.068, 9342.392)},
            {2625, "SubmergedQuest1",     2, "Coral Pirate",            V(10778.875, -2087.724, 9265.184), V(10808.601, -2030.361, 9364.233)},
            {2650, "SubmergedQuest2",     1, "Sea Chanter",              V(10880.686, -2086.200, 10032.624), V(10671.272, -2057.592, 10047.259)},
            {2675, "SubmergedQuest2",     2, "Ocean Prophet",            V(10880.686, -2086.200, 10032.624), V(11008.520, -2007.728, 10223.079)},
            {2700, "SubmergedQuest3",     1, "High Disciple",             V(9640.088, -1992.445, 9613.652), V(9750.416, -1966.939, 9753.360)},
            {2725, "SubmergedQuest3",     2, "Grand Devotee",             V(9640.088, -1992.445, 9613.652), V(9611.705, -1993.471, 9882.688)},
        },
    }

    function GetQuestData()
        local level = getLevel()
        local list = World1 and QUESTS[1] or (World2 and QUESTS[2] or QUESTS[3])
        local pick = list[1]
        for _, q in ipairs(list) do
            if level >= q[1] then pick = q else break end
        end
        -- tên quest, số quest, tên quái, vị trí NPC, vị trí quái
        return pick[2], pick[3], pick[4], pick[5], pick[6]
    end

    local spawnCache = {}
    local function norm(n)
        local s = string.lower(tostring(n))
        s = string.gsub(s, "%s*%[.-%]%s*$", "")
        s = string.gsub(s, "possessed", "posessed")
        return s
    end

    -- Tìm điểm hồi sinh THẬT của quái trong workspace._WorldOrigin.EnemySpawns
    -- Cache theo mobName + vùng gần nearPos để tránh "Pirate"/"Bandit" lấy nhầm đảo khác.
    function GetQuestMobSpawn(mobName, nearPos)
        if not mobName then return nil end
        local origin = nearPos
        if not origin then
            local hrp = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
            origin = hrp and hrp.Position
        end
        local cacheKey = tostring(mobName)
        if origin then
            cacheKey = cacheKey .. string.format("|%d|%d|%d", math.floor(origin.X / 500), math.floor(origin.Y / 200), math.floor(origin.Z / 500))
        end
        local cached = spawnCache[cacheKey]
        if cached and tick() - cached.t < 8 then return cached.pos end

        local want = norm(mobName)
        local best, bestDist = nil, math.huge
        -- Có toạ độ khu quái đã biết (nearPos): chỉ nhận điểm hồi sinh trong 1500 studs quanh đó,
        -- tránh lấy nhầm spawn cùng tên ở đảo khác rồi bay đi (vd. "Pirate" ở Pirate Village lv30).
        local spawnLimit = nearPos and 1500 or 2500
        local wo = workspace:FindFirstChild("_WorldOrigin")
        local spawns = wo and wo:FindFirstChild("EnemySpawns")
        if spawns then
            for pass = 1, 2 do
                for _, sp in ipairs(spawns:GetChildren()) do
                    local n = norm(sp.Name)
                    if (pass == 1 and n == want) or (pass == 2 and string.find(n, want, 1, true)) then
                        local pos
                        if sp:IsA("BasePart") then
                            pos = sp.Position
                        else
                            local ok, cf = pcall(function() return sp:GetPivot() end)
                            pos = ok and cf and cf.Position or nil
                        end
                        if pos then
                            local d = origin and (pos - origin).Magnitude or 0
                            if origin and d > spawnLimit then
                                -- bỏ qua spawn quá xa khu quái đã biết
                            elseif d < bestDist then
                                best, bestDist = pos, d
                            end
                        end
                    end
                end
                if best and bestDist <= spawnLimit then break end
            end
        end

        if (not best or bestDist > math.max(spawnLimit, 3500)) and nearPos then
            best = nearPos
        end

        spawnCache[cacheKey] = {t = tick(), pos = best}
        return best
    end
end

-- HÀM LẤY NHIỆM VỤ ĐẢO XƯƠNG (HAUNTED CASTLE) DỰA THEO CẤP ĐỘ
local function GetHauntedQuestData()
    local level = getLevel()
    if level < 2000 then
        return "HauntedQuest1", 1, "Reborn Skeleton", Vector3.new(-9479.22, 141.22, 5566.09), Vector3.new(-8763.72, 165.72, 6159.86)
    elseif level < 2025 then
        return "HauntedQuest1", 2, "Living Zombie", Vector3.new(-9479.22, 141.22, 5566.09), Vector3.new(-10144.13, 138.63, 5838.09)
    elseif level < 2050 then
        return "HauntedQuest2", 1, "Demonic Soul", Vector3.new(-9516.99, 172.02, 6078.47), Vector3.new(-9505.34, 172.10, 6158.99)
    else
        return "HauntedQuest2", 2, "Posessed Mummy", Vector3.new(-9516.99, 172.02, 6078.47), Vector3.new(-9582.02, 6.25, 6205.48)
    end
end

-- ===================== HỆ THỐNG QUÉT QUEST =====================
-- Vấn đề cũ: chỉ dựa vào Main.Quest.Visible. Nếu bản game của bạn dùng giao diện quest khác
-- thì script luôn tưởng "chưa có quest" -> nhận lại liên tục. Bản này dùng 3 lớp phát hiện:
--   (1) Main.Quest.Visible (kiểu cũ)
--   (2) quét mọi TextLabel đang hiện có chữ "Defeat ... <tên quái>" (kiểu giao diện mới)
--   (3) dự phòng: tự đếm số quái đã giết từ lúc nhận quest, đủ số mới nhận tiếp

-- (Gom biến vào bảng Q vì Luau giới hạn 200 biến local ở cấp cao nhất)
Q = {
    QUEST_DEBUG = true,          -- in log [Quest] ra console (F9)
    QUEST_HIDE_GRACE = 0.5,      -- quest vừa xong -> chờ rồi nhận quest mới
    QUEST_LOST_WAIT = 10,        -- GUI tắt khi CHƯA đánh đủ -> chờ lâu hơn
    QUEST_RETRY_DELAY = 2,       -- tối thiểu giữa 2 lần gọi StartQuest
    QUEST_RESPAWN_WAIT = 3,      -- chờ GUI load lại sau khi hồi sinh
    QUEST_DEFAULT_KILLS = 8,     -- số quái mặc định khi không đọc được tiến độ (chế độ dự phòng)
    QUEST_MAX_TIME = 240,        -- chế độ dự phòng: tối đa bao lâu coi là còn quest
    questAttempts = 0, lastQuestAttempt = 0, questGiveUpUntil = 0,
    acceptedQuestKey = nil,
    lastQuestSeen = 0,
    lastCharSpawn = tick(),
    lastCur = nil, lastTotal = nil,
    genericSeenAt = 0,
    currentQuestMobName = nil,
    guiDetectionWorks = false,
    questAcceptedAt = 0,
    killsSinceAccept = 0,
    hookedMobs = setmetatable({}, {__mode = "k"}),
}

function Q.qlog(...)
    if Q.QUEST_DEBUG then print("[Quest]", ...) end
end

local function getCommF()
    local remotes = ReplicatedStorage:FindFirstChild("Remotes")
    return remotes and remotes:FindFirstChild("CommF_")
end

-- Chuẩn hoá tên quái: bỏ "[Lv. x]", gộp chính tả "Possessed/Posessed"
Q._normMemo = Q._normMemo or {}
function Q.normMob(n)
    local key = tostring(n)
    local hit = Q._normMemo[key]
    if hit then return hit end
    local s = string.lower(key)
    s = string.gsub(s, "%s*%[.-%]%s*$", "")
    s = string.gsub(s, "possessed", "posessed")
    Q._normMemo[key] = s
    return s
end

-- 2 = trùng tên hoàn toàn, 1 = tên chứa tên quest, 0 = không khớp
function Q.mobMatches(enemyName, questMob)
    if not questMob then return 0 end
    local a, b = Q.normMob(enemyName), Q.normMob(questMob)
    if a == b then return 2 end
    if string.find(a, b, 1, true) then return 1 end
    return 0
end

-- SEA 1: CỔNG VÀO UNDERWATER CITY (đảo dưới nước / Fishman).
-- Lỗi cũ: script gọi requestEntrance ngay tại chỗ đang đứng nên không vào được. Phải BAY TỚI CỔNG VÀO trước,
-- tới sát cổng rồi mới gọi requestEntrance thì game mới dịch chuyển xuống thành phố.
-- Nếu cổng không đúng chỗ trên bản game của bạn, sửa toạ độ ở Q.FISHMAN_GATE.
Q.FISHMAN_GATE = Vector3.new(4055.44, -3.97, -1812.64)   -- tâm xoáy nước vào Underwater City (toạ độ do bạn cung cấp)
Q.flyingToGate = false
-- Thời gian ĐỨNG CHỜ ở cổng (giây) để game kịp dịch chuyển xuống / lên Underwater City (chỉnh trong tab Config).
Q.PORTAL_WAIT = 6
Q.gatePart = nil
Q.gateScanAt = -100

-- Cổng vào Underwater City là XOÁY NƯỚC (whirlpool) giữa 3 hòn đá, nằm giữa Frozen Village và Prison.
-- Chạm vào tâm xoáy nước là được dịch chuyển xuống thành phố. Ưu tiên tìm part "whirlpool" thật trong map,
-- nếu không thấy thì dùng toạ độ dự phòng Q.FISHMAN_GATE.
function Q.getGate()
    if tick() - Q.gateScanAt > 30 then
        Q.gateScanAt = tick()
        Q.gatePart = nil
        local map = workspace:FindFirstChild("Map")
        if map then
            local best, bestD = nil, 2500
            for _, d in ipairs(map:GetDescendants()) do
                if d:IsA("BasePart") and string.find(string.lower(d.Name), "whirlpool", 1, true) then
                    local dd = (d.Position - Q.FISHMAN_GATE).Magnitude
                    if dd < bestD then best, bestD = d, dd end
                end
            end
            Q.gatePart = best
        end
    end
    if Q.gatePart and Q.gatePart.Parent then return Q.gatePart.Position, Q.gatePart end
    return Q.FISHMAN_GATE, nil
end

-- Trả về true nếu còn đang bay tới cổng (vòng farm nên chờ frame sau); false nếu đã ở sát cổng.
function Q.flyToFishmanGate(hrp)
    local gate = Q.getGate()
    local dist = (hrp.Position - gate).Magnitude

    if dist > 25 then
        Q.gateArriveAt = nil
        if not currentFlyTween or not Q.flyingToGate then
            if currentFlyTween then pcall(function() currentFlyTween:Cancel() end) end
            Q.flyingToGate = true
            local target = CFrame.new(gate + Vector3.new(0, 3, 0))
            local tw = TweenService:Create(hrp, TweenInfo.new(dist / flySpeed, Enum.EasingStyle.Linear), {CFrame = target})
            currentFlyTween = tw
            tw:Play()
            tw.Completed:Connect(function()
                if currentFlyTween == tw then currentFlyTween = nil end
                Q.flyingToGate = false
            end)
            Q.qlog("Sea 1: bay tới cổng vào Underwater City", gate)
        end
        return true
    end
    -- đã tới sát cổng: dừng tween & đứng yên trước khi gọi requestEntrance
    if currentFlyTween and Q.flyingToGate then
        pcall(function() currentFlyTween:Cancel() end)
        currentFlyTween = nil
    end
    Q.flyingToGate = false
    -- Trong luồng mua võ, giữ nguyên vị trí đạt được bằng đường bay; chỉ căn nhẹ
    -- ở cổng cho các luồng khác để không biến hành trình mua Fishman thành teleport.
    if not (_G.BuyMeleeActive == true) then
        hrp.CFrame = CFrame.new(gate + Vector3.new(0, 2, 0))
    end
    hrp.AssemblyLinearVelocity = Vector3.zero
    -- ĐỨNG CHỜ ở cổng một khoảng thời gian rồi mới chạm xoáy / gọi requestEntrance
    if not Q.gateArriveAt then
        Q.gateArriveAt = tick()
        Q.qlog("Sea 1: tới cổng, chờ " .. Q.PORTAL_WAIT .. "s trước khi xuống đảo dưới nước")
    end
    if tick() - Q.gateArriveAt < Q.PORTAL_WAIT then return true end
    local _, part = Q.getGate()
    if part and typeof(firetouchinterest) == "function" then
        pcall(function()
            firetouchinterest(hrp, part, 0)
            firetouchinterest(hrp, part, 1)
        end)
    end
    return false
end

-- SEA 1: ĐIỂM THOÁT UNDERWATER CITY.
-- Farm level xong ở đảo dưới nước (level 450+ nhiệm vụ kế tiếp nằm trên mặt biển / Sky Island) thì bay tới
-- toạ độ này để rời thành phố trước khi đi tới mục tiêu kế tiếp.
Q.UNDERWATER_EXIT = Vector3.new(61171.62, -3.95, 1953.0)
Q.flyingToExit = false
-- Điểm thoát dùng riêng cho Auto Pickup Fruit: đang ở Underwater City mà trái rơi ở ngoài -> bay tới đây trước.
Q.UNDERWATER_FRUIT_EXIT = Vector3.new(61171.62, -3.95, 1953.09)

-- Đang ở trong Underwater City (đảo dưới nước Sea 1)? Thành phố nằm ở X > 50000.
function Q.inUnderwaterCity(hrp)
    return World1 == true and hrp ~= nil and hrp.Position.X > 50000
end

-- Chạm các part xoáy nước / cổng / portal quanh điểm thoát để được dịch chuyển ra ngoài.
-- Danh sách part được quét tối đa 15 giây một lần (trước đây quét lại toàn bộ Map mỗi 1-2 giây).
Q._exitPartsCache = nil
function Q.touchUnderwaterExit(hrp, ex)
    if typeof(firetouchinterest) ~= "function" then return end
    local c = Q._exitPartsCache
    if not c or tick() - c.at > 15 or (c.ex - ex).Magnitude > 1 then
        local list = {}
        local map = workspace:FindFirstChild("Map")
        if map then
            for _, d in ipairs(map:GetDescendants()) do
                if d:IsA("BasePart") and (d.Position - ex).Magnitude <= 80 then
                    local n = string.lower(d.Name)
                    if string.find(n, "whirlpool", 1, true) or string.find(n, "portal", 1, true) or string.find(n, "exit", 1, true)
                        or string.find(n, "gate", 1, true) or string.find(n, "teleport", 1, true) then
                        list[#list + 1] = d
                    end
                end
            end
        end
        c = {at = tick(), ex = ex, list = list}
        Q._exitPartsCache = c
    end
    for _, d in ipairs(c.list) do
        if d.Parent then pcall(function() firetouchinterest(hrp, d, 0); firetouchinterest(hrp, d, 1) end) end
    end
end

-- Trả về true nếu còn đang bay tới / chờ dịch chuyển ở điểm thoát (vòng farm nên chờ), false khi xong/bỏ cuộc.
-- Thoát đảo dưới nước phải NHANH: tốc độ cao, chờ cổng ngắn, spam requestEntrance sớm.
Q.EXIT_FLY_SPEED = 520          -- studs/s khi bay tới vòng xoáy thoát (không dùng flySpeed 190 chậm)
Q.EXIT_PORTAL_WAIT = 1.2        -- chỉ đứng chờ ngắn rồi gọi requestEntrance (không dùng PORTAL_WAIT 6s)

function Q.flyToUnderwaterExit(hrp)
    local ex = Q.UNDERWATER_EXIT
    local exitCF = CFrame.new(ex + Vector3.new(0, 2, 0))
    local dist = (hrp.Position - ex).Magnitude
    local exitSpeed = math.clamp(tonumber(Q.EXIT_FLY_SPEED) or 520, 300, 700)
    local waitGate = math.clamp(tonumber(Q.EXIT_PORTAL_WAIT) or 1.2, 0.4, 6)

    if dist > 12 then
        Q.exitNearAt = nil
        -- Chỉ tạo tween mới nếu chưa đang bay thoát, hoặc tween cũ đã chết / quá chậm
        local needNew = (not Q.flyingToExit) or (not currentFlyTween)
            or (currentFlyTween and currentFlyTween.PlaybackState ~= Enum.PlaybackState.Playing)
        if needNew then
            if currentFlyTween then pcall(function() currentFlyTween:Cancel() end) end
            if currentMoveTween then pcall(function() currentMoveTween:Cancel() end); currentMoveTween = nil end
            Q.flyingToExit = true
            local duration = math.max(dist / exitSpeed, 0.05)
            local tw = TweenService:Create(hrp, TweenInfo.new(duration, Enum.EasingStyle.Linear), {CFrame = exitCF})
            currentFlyTween = tw
            tw:Play()
            tw.Completed:Connect(function()
                if currentFlyTween == tw then currentFlyTween = nil end
                Q.flyingToExit = false
            end)
            Q.qlog("Sea 1: bay NHANH tới điểm thoát Underwater", ex, "speed", exitSpeed)
        end
        return true
    end

    -- Đã sát vòng xoáy: dừng bay, đứng yên, gọi thoát ngay
    if currentFlyTween and Q.flyingToExit then
        pcall(function() currentFlyTween:Cancel() end)
        currentFlyTween = nil
    end
    Q.flyingToExit = false
    Q.exitNearAt = Q.exitNearAt or tick()
    hrp.CFrame = exitCF
    hrp.AssemblyLinearVelocity = Vector3.zero
    hrp.AssemblyAngularVelocity = Vector3.zero

    -- Chờ rất ngắn rồi chạm + requestEntrance liên tục (mỗi ~0.8s)
    if tick() - Q.exitNearAt >= waitGate and tick() - (Q.exitTouchAt or 0) > 0.8 then
        Q.exitTouchAt = tick()
        Q.touchUnderwaterExit(hrp, ex)
        local commF = getCommF()
        if commF then
            local surfaceEntrance = Vector3.new(61163.8515625, 5.342342376708252, 1819.7841796875)
            pcall(function()
                commF:InvokeServer("requestEntrance", surfaceEntrance)
            end)
            Q.qlog("Sea 1: requestEntrance thoát Underwater City ->", surfaceEntrance)
        end
    end

    -- chờ dịch chuyển tối đa ~12 giây rồi bỏ cuộc để không kẹt farm chest
    if tick() - Q.exitNearAt > waitGate + 12 then
        Q.qlog("Sea 1: đứng ở điểm thoát quá lâu mà chưa ra ngoài -> bỏ qua")
        return false
    end
    return true
end

-- Thoát Underwater City qua xoáy nước cho MỌI chức năng Sea 1 (farm level/boss, chest, Saber, nhặt trái, mua võ).
-- Trả về true nếu còn đang xử lý (người gọi nên chờ), false khi đã ở ngoài hoặc tạm bỏ cuộc.
-- Thử lại tối đa 3 lượt; vẫn kẹt thì nghỉ 30 giây rồi mới thử lại.
function Q.leaveUnderwaterCity(hrp)
    if not Q.inUnderwaterCity(hrp) then
        Q.exitTries, Q.exitGiveUpAt = 0, nil
        return false
    end
    if Q.exitGiveUpAt and tick() < Q.exitGiveUpAt then return false end
    Q.exitGiveUpAt = nil
    if Q.flyToUnderwaterExit(hrp) then return true end
    Q.exitTries = (Q.exitTries or 0) + 1
    Q.exitNearAt = nil
    if Q.exitTries >= 3 then
        Q.exitTries = 0
        Q.exitGiveUpAt = tick() + 30
        Q.qlog("Sea 1: 3 lượt thoát Underwater City đều thất bại -> nghỉ 30s rồi thử lại")
        return false
    end
    return true
end

-- =========================================================
-- SUBMERGED: MỞ HỘI THOẠI SUBMARINE WORKER + TỰ BẤM NÚT "Yes"
-- (dùng khi remote RF/SubmarineWorkerSpeak không đưa được xuống)
-- =========================================================
function Q.submergedFindWorker()
    local best, bestScore = nil, math.huge
    local expected = SUBMERGED_WORKER_POS

    -- Ưu tiên đúng NPC ở Tiki Outpost, tránh lấy nhầm một part trùng tên.
    pcall(function()
        for _, v in ipairs(workspace:GetDescendants()) do
            if v.Name == "Submarine Worker" and (v:IsA("Model") or v:IsA("BasePart")) then
                local pos
                if v:IsA("BasePart") then
                    pos = v.Position
                else
                    local ok, pivot = pcall(function() return v:GetPivot() end)
                    if ok and pivot then pos = pivot.Position end
                end
                if pos then
                    local score = (pos - expected).Magnitude
                    if not v:IsA("Model") then score = score + 3 end
                    if score < bestScore then
                        best, bestScore = v, score
                    end
                end
            end
        end
    end)
    return best
end

function Q.submergedOpenDialog(worker)
    if not worker then return false end
    local char = LocalPlayer.Character
    local root = char and char:FindFirstChild("HumanoidRootPart")
    local wpos
    pcall(function()
        wpos = worker:IsA("BasePart") and worker.Position or worker:GetPivot().Position
    end)

    -- Quay mặt về phía NPC
    if root and wpos then
        pcall(function()
            root.CFrame = CFrame.lookAt(root.Position, Vector3.new(wpos.X, root.Position.Y, wpos.Z))
        end)
    end

    local found = false

    -- 1) ProximityPrompt (trong NPC; nếu không có thì tìm prompt gần NPC)
    local prompts = {}
    pcall(function()
        for _, p in ipairs(worker:GetDescendants()) do
            if p:IsA("ProximityPrompt") then table.insert(prompts, p) end
        end
        if #prompts == 0 and wpos then
            for _, p in ipairs(workspace:GetDescendants()) do
                if p:IsA("ProximityPrompt") then
                    local par = p.Parent
                    local pp = par and (par:IsA("BasePart") and par.Position or (par:IsA("Attachment") and par.WorldPosition))
                    if pp and (pp - wpos).Magnitude < 25 then table.insert(prompts, p) end
                end
            end
        end
    end)
    for _, p in ipairs(prompts) do
        found = true
        pcall(function()
            p.Enabled = true
            p.HoldDuration = 0
            p.RequiresLineOfSight = false
            if p.MaxActivationDistance < 30 then p.MaxActivationDistance = 30 end
        end)
        if typeof(fireproximityprompt) == "function" then
            pcall(fireproximityprompt, p)
        end
        -- Fallback bằng phím thật kể cả khi fireproximityprompt tồn tại nhưng không mở hội thoại.
        if okVIM and VirtualInputManager then
            pcall(function()
                local key = p.KeyboardKeyCode ~= Enum.KeyCode.Unknown and p.KeyboardKeyCode or Enum.KeyCode.E
                VirtualInputManager:SendKeyEvent(true, key, false, game)
                task.wait(0.15)
                VirtualInputManager:SendKeyEvent(false, key, false, game)
            end)
        end
    end

    -- 2) ClickDetector
    pcall(function()
        for _, cd in ipairs(worker:GetDescendants()) do
            if cd:IsA("ClickDetector") then
                found = true
                if typeof(fireclickdetector) == "function" then fireclickdetector(cd) end
            end
        end
    end)

    -- 3) Dự phòng thêm: click vào NPC trên màn hình kể cả khi prompt đã được thử nhưng không phản hồi
    if okVIM and VirtualInputManager and wpos then
        pcall(function()
            local cam = workspace.CurrentCamera
            local v, onScreen = cam:WorldToViewportPoint(wpos + Vector3.new(0, 1.5, 0))
            if onScreen then
                local inset = game:GetService("GuiService"):GetGuiInset()
                VirtualInputManager:SendMouseButtonEvent(v.X, v.Y + inset.Y, 0, true, game, 0)
                task.wait(0.05)
                VirtualInputManager:SendMouseButtonEvent(v.X, v.Y + inset.Y, 0, false, game, 0)
            end
        end)
    end
    return found
end

-- GUI có đang hiển thị thật sự không (kiểm tra cả chuỗi cha)
function Q.submergedGuiVisible(o, pg)
    local n = o
    while n and n ~= pg do
        if n:IsA("GuiObject") and not n.Visible then return false end
        if n:IsA("ScreenGui") and not n.Enabled then return false end
        n = n.Parent
    end
    return true
end

-- Tìm nút theo chữ (vd "yes"); trả về GuiButton hoặc khung chứa chữ
function Q.submergedFindButton(word)
    local pg = LocalPlayer:FindFirstChild("PlayerGui")
    if not pg then return nil end
    for _, v in ipairs(pg:GetDescendants()) do
        if (v:IsA("TextLabel") or v:IsA("TextButton")) and Q.submergedGuiVisible(v, pg) then
            local t = tostring(v.Text):gsub("%s", ""):lower()
            if t == word and v.AbsoluteSize.X > 0 then
                local node = v
                while node and node ~= pg do
                    if node:IsA("GuiButton") then return node end
                    node = node.Parent
                end
                return v.Parent
            end
        end
    end
    return nil
end

function Q.submergedFindYesButton()
    return Q.submergedFindButton("yes")
end

-- Đọc câu thoại NPC đang hiện (để log + nhận biết bước mời xuống đảo)
function Q.submergedDialogText()
    local pg = LocalPlayer:FindFirstChild("PlayerGui")
    if not pg then return "" end
    local best = ""
    for _, v in ipairs(pg:GetDescendants()) do
        if v:IsA("TextLabel") and Q.submergedGuiVisible(v, pg) then
            local t = tostring(v.Text)
            if #t > 20 and #t > #best and v.AbsoluteSize.X > 100 then best = t end
        end
    end
    return best
end

function Q.submergedInside()
    local char = LocalPlayer.Character
    local root = char and char:FindFirstChild("HumanoidRootPart")
    if not root then return false end
    local p = root.Position
    local dx, dz = p.X - 10480, p.Z - 9800
    return p.Y < SUBMERGED_Y and (dx * dx + dz * dz) <= (4300 * 4300)
end

function Q.submergedClickGui(obj)
    if not obj then return false end
    if typeof(firesignal) == "function" and obj:IsA("GuiButton") then
        pcall(function() firesignal(obj.MouseButton1Down) end)
        pcall(function() firesignal(obj.MouseButton1Click) end)
        pcall(function() firesignal(obj.MouseButton1Up) end)
        pcall(function() firesignal(obj.Activated) end)
    end
    if okVIM and VirtualInputManager then
        pcall(function()
            local inset = game:GetService("GuiService"):GetGuiInset()
            local pos, size = obj.AbsolutePosition, obj.AbsoluteSize
            local x = pos.X + size.X / 2
            local y = pos.Y + size.Y / 2 + inset.Y
            VirtualInputManager:SendMouseMoveEvent(x, y, game)
            task.wait(0.05)
            VirtualInputManager:SendMouseButtonEvent(x, y, 0, true, game, 0)
            task.wait(0.05)
            VirtualInputManager:SendMouseButtonEvent(x, y, 0, false, game, 0)
        end)
    end
    return true
end

-- Hội thoại nhiều bước: cứ thấy nút "Yes" là bấm, lặp tới khi xuống được đảo.
-- Trả về true nếu đã bấm được ít nhất 1 lần.
function Q.submergedViaDialog(worker)
    Q.submergedOpenDialog(worker)
    local clickedAny, lastClick, lastOpen, lastText = false, 0, tick(), ""
    for _ = 1, 45 do   -- tối đa ~13 giây
        task.wait(0.3)
        if Q.submergedInside() then return true end

        local txt = Q.submergedDialogText()
        if txt ~= "" and txt ~= lastText then
            lastText = txt
            Q.qlog("Submerged: NPC nói -> " .. txt:sub(1, 80))
        end

        local btn = Q.submergedFindYesButton()
        if btn then
            if tick() - lastClick > 0.8 then
                lastClick = tick()
                clickedAny = true
                Q.qlog("Submerged: bấm Yes")
                Q.submergedClickGui(btn)
            end
        elseif tick() - lastOpen > 2.5 and not clickedAny then
            -- chưa có hộp thoại -> mở lại (nói chuyện lại với NPC)
            lastOpen = tick()
            Q.submergedOpenDialog(worker)
        end
    end
    return clickedAny
end

-- Nhận diện Thuyền Ma dùng chung cho Auto Level, Boss, Material và các luồng di chuyển.
-- Vùng được nới rộng để không đổi phía cổng khi NPC di chuyển/đứng sát mép thân tàu.
Q.CURSED_SHIP_CONFIRM_SECONDS = 0.55
Q.CursedShipTargetSideStates = Q.CursedShipTargetSideStates or {}

function Q.isCursedShipPosition(pos)
    return pos ~= nil
        and pos.X >= 500 and pos.X <= 1700
        and pos.Z >= 32200 and pos.Z <= 34100
end

-- Trả về side ổn định và cờ pending. Khi mục tiêu vừa đổi phía, phải thấy vị trí mới
-- ổn định đủ 0,55 giây; trong thời gian xác nhận, caller phải đợi thay vì tự bay thẳng.
function Q.getStableCursedShipTargetSide(pos, sourceKey, forceInside)
    -- Cursed Captain là boss thuộc Thuyền Ma kể cả khi HRP tạm lệch khỏi vùng tọa độ.
    local rawInside = forceInside == true or Q.isCursedShipPosition(pos)
    local key = tostring(sourceKey or "default")
    local now = tick()
    local states = Q.CursedShipTargetSideStates
    local state = states[key]

    if not state then
        -- Lần đầu quan sát cũng cần xác nhận, tránh một tọa độ NPC vừa stream sai làm chọn cổng ngay.
        state = {stable = nil, candidate = rawInside, candidateSince = now}
        states[key] = state
        return rawInside, true
    end

    if state.stable == nil then
        if rawInside ~= state.candidate then
            state.candidate = rawInside
            state.candidateSince = now
        end
        if now - (state.candidateSince or now) >= Q.CURSED_SHIP_CONFIRM_SECONDS then
            state.stable = rawInside
            state.candidate = rawInside
            state.candidateSince = now
            return state.stable, false
        end
        return rawInside, true
    end

    if rawInside == state.stable then
        state.candidate = rawInside
        state.candidateSince = now
        return state.stable, false
    end

    if state.candidate ~= rawInside then
        state.candidate = rawInside
        state.candidateSince = now
    end

    if now - (state.candidateSince or now) >= Q.CURSED_SHIP_CONFIRM_SECONDS then
        state.stable = rawInside
        state.candidate = rawInside
        state.candidateSince = now
        return state.stable, false
    end

    return state.stable, true
end

-- =========================================================
-- SEA 3 SMART PORTAL ROUTER
-- Improved: verify the local entry before flying to it, recheck cached state, confirm
-- each teleport, rescan at intermediate hubs, and allow extra time for routed trips.
-- Tuyến hỗ trợ:
--   Castle on the Sea <-> Mansion / Floating Turtle
--   Castle on the Sea <-> Hydra Island
-- Floating Turtle <-> Hydra Island sẽ đi qua Castle on the Sea.
-- Quan trọng: nếu không quét thấy portal hoạt động / có dấu hiệu bị khóa,
-- makePlan trả nil và hệ thống bay bình thường, không bay tới cổng.
-- =========================================================
Q.ThirdSeaPortals = Q.ThirdSeaPortals or {}
Q.ThirdSeaPortals.cache = Q.ThirdSeaPortals.cache or {}
Q.ThirdSeaPortals.deniedUntil = Q.ThirdSeaPortals.deniedUntil or {}
Q.ThirdSeaPortals.status = Q.ThirdSeaPortals.status or "Idle"
Q.ThirdSeaPortals.lastDenialScan = 0
Q.ThirdSeaPortals.denialSeenUntil = Q.ThirdSeaPortals.denialSeenUntil or 0

Q.ThirdSeaPortals.hubs = {
    ["Castle on the Sea"] = {
        center = Vector3.new(-5017.4, 314.8, -2823.0),
        portal = Vector3.new(-5092.0, 315.0, -3130.0),
        radius = 1450,
    },
    ["Floating Turtle"] = {
        center = Vector3.new(-13274.5, 531.8, -7579.2),
        portal = Vector3.new(-12471.2, 374.9, -7551.7),
        radius = 1,
    },
    ["Hydra Island"] = {
        center = Vector3.new(5228.9, 603.9, 345.0),
        portal = Vector3.new(5756.0, 610.0, -282.0),
        radius = 1,
    },
}

function Q.ThirdSeaPortals.tp3Lower(value)
    return string.lower(tostring(value or ""))
end

function Q.ThirdSeaPortals.tp3DistanceXZ(a, b)
    local dx, dz = a.X - b.X, a.Z - b.Z
    return math.sqrt(dx * dx + dz * dz)
end

function Q.ThirdSeaPortals.classify(pos)
    if not World3 or not pos then return nil end
    -- Bounding boxes deliberately exclude Deep Forest, Great Tree and Sea of Treats;
    -- this router only handles the three portal-connected hubs requested.
    if pos.X >= -6800 and pos.X <= -3900 and pos.Z >= -4750 and pos.Z <= -1650 then
        return "Castle on the Sea"
    end
    -- Floating Turtle / Mansion + rìa đảo (Electric Claw NPC ~ -10370, -10126 nằm ngoài khung cũ -10600).
    -- Mở rộng X tới -9800 và Z một chút để mua võ / farm vẫn nhận diện đúng hub portal.
    if pos.X >= -16000 and pos.X <= -9800 and pos.Z >= -11500 and pos.Z <= -4800 then
        return "Floating Turtle"
    end
    -- Hydra Island + khu đảo phụ nữ (Amazon / Female Islander) quanh X~5400, Z~750
    if pos.X >= 3500 and pos.X <= 7800 and pos.Z >= -2200 and pos.Z <= 2500 then
        return "Hydra Island"
    end
    return nil
end

-- Nhận diện đảo xuất phát có dung sai: đang ở ngoài khung chính (bến tàu, ven biển, rìa đảo)
-- nhưng vẫn gần một hub thì coi như đang ở hub đó, để Mua võ vẫn đi cổng thay vì bay thẳng qua biển.
function Q.ThirdSeaPortals.classifyNear(pos)
    local exact = Q.ThirdSeaPortals.classify(pos)
    if exact or not World3 or not pos then return exact end
    local best, bestD
    for name, info in pairs(Q.ThirdSeaPortals.hubs) do
        local d = Q.ThirdSeaPortals.tp3DistanceXZ(pos, info.center)
        local lim = (name == "Castle on the Sea") and 2400 or 1900
        if d <= lim and (not bestD or d < bestD) then best, bestD = name, d end
    end
    return best
end

-- Dự phòng khi không xác minh được portal trên map: đứng ở điểm cổng đã biết của đảo hiện tại
-- rồi gọi requestEntrance tới điểm cổng của đảo kế tiếp (Hydra/Turtle -> Castle -> đích).
function Q.ThirdSeaPortals.remoteFallback(fromIsland, targetIsland, speed, active)
    local route = Q.ThirdSeaPortals.buildRoute(fromIsland, targetIsland)
    if not route then return false end
    local commF = getCommF()
    if not commF then return false end
    local current = fromIsland
    for _, nextIsland in ipairs(route) do
        if active and not active() then return false end
        local here = Q.ThirdSeaPortals.tp3GetRoot(nil)
        if not here then return false end
        if Q.ThirdSeaPortals.classifyNear(here.Position) == nextIsland then
            current = nextIsland
        else
            local src = Q.ThirdSeaPortals.hubs[current]
            local dst = Q.ThirdSeaPortals.hubs[nextIsland]
            if not src or not dst then return false end
            Q.ThirdSeaPortals.status = "Dự phòng: bay tới cổng " .. current .. " rồi requestEntrance → " .. nextIsland
            _G.MinhHubThirdSeaPortalStatus = Q.ThirdSeaPortals.status
            -- Tải map quanh cổng trước (StreamingEnabled) rồi bay tới sát điểm cổng
            _G.MHSpawn(function() pcall(function() LocalPlayer:RequestStreamAroundAsync(src.portal) end) end)
            if not Q.ThirdSeaPortals.tp3MoveRootTo(src.portal + Vector3.new(0, 2, 0), speed, active) then return false end
            task.wait(0.6)
            -- Thử lần lượt các toạ độ đích mà server chấp nhận cho requestEntrance của từng đảo
            local destArgs = { dst.portal }
            if nextIsland == "Hydra Island" then destArgs[#destArgs + 1] = Vector3.new(5661.5322265625, 1013.0907592773438, -334.9649963378906) end
            if nextIsland == "Floating Turtle" then destArgs[#destArgs + 1] = Vector3.new(-12471.169921875, 374.94024658203, -7551.677734375) end
            if nextIsland == "Castle on the Sea" then destArgs[#destArgs + 1] = Vector3.new(-5072.5, 314.5, -3151.2) end
            local arrived = false
            for attempt = 1, 6 do
                if active and not active() then return false end
                local arg = destArgs[((attempt - 1) % #destArgs) + 1]
                -- đứng sát điểm cổng trước mỗi lần gọi (server kiểm tra khoảng cách tới cổng)
                local rr = Q.ThirdSeaPortals.tp3GetRoot(nil)
                if rr and (rr.Position - src.portal).Magnitude > 25 then
                    rr.CFrame = CFrame.new(src.portal + Vector3.new(0, 2, 0))
                    rr.AssemblyLinearVelocity = Vector3.zero
                end
                pcall(function() commF:InvokeServer("requestEntrance", arg) end)
                local t0 = tick()
                while tick() - t0 < 2.5 do
                    local r = Q.ThirdSeaPortals.tp3GetRoot(nil)
                    if r and Q.ThirdSeaPortals.classify(r.Position) == nextIsland then arrived = true break end
                    task.wait(0.15)
                end
                if arrived then break end
            end
            if not arrived then return false end
            Q.ThirdSeaPortals.cache = {}
            current = nextIsland
            task.wait(0.4)
        end
    end
    local r = Q.ThirdSeaPortals.tp3GetRoot(nil)
    return r ~= nil and Q.ThirdSeaPortals.classify(r.Position) == targetIsland
end

function Q.ThirdSeaPortals.tp3ValueIsTrue(value)
    if value == true or value == 1 then return true end
    if type(value) == "string" then
        local s = Q.ThirdSeaPortals.tp3Lower(value)
        return s == "true" or s == "yes" or s == "1" or s == "unlocked" or s == "defeated"
    end
    return false
end

function Q.ThirdSeaPortals.tp3ReadUnlockFlag()
    -- Optional override for executors/builds that expose the game's saved unlock state.
    if _G.MinhHubThirdSeaPortalsUnlocked ~= nil then
        return _G.MinhHubThirdSeaPortalsUnlocked == true
    end
    local roots = {LocalPlayer}
    local data = LocalPlayer and LocalPlayer:FindFirstChild("Data")
    if data then roots[#roots + 1] = data end
    local positive, negative = false, false
    local function inspectNameValue(name, value)
        local n = Q.ThirdSeaPortals.tp3Lower(name):gsub("[^%w]", "")
        local relevant = (string.find(n, "ripindra", 1, true) ~= nil and
                (string.find(n, "defeat", 1, true) ~= nil or string.find(n, "kill", 1, true) ~= nil or string.find(n, "portal", 1, true) ~= nil))
            or string.find(n, "thirdseaportalunlocked", 1, true) ~= nil
            or string.find(n, "hydraportalunlocked", 1, true) ~= nil
            or string.find(n, "mansionportalunlocked", 1, true) ~= nil
        if not relevant then return end
        if Q.ThirdSeaPortals.tp3ValueIsTrue(value) then positive = true else negative = true end
    end
    for _, root in ipairs(roots) do
        if root then
            local okA, attrs = pcall(function() return root:GetAttributes() end)
            if okA and type(attrs) == "table" then
                for name, value in pairs(attrs) do inspectNameValue(name, value) end
            end
            local okD, desc = pcall(function() return root:GetDescendants() end)
            if okD then
                for _, obj in ipairs(desc) do
                    if obj:IsA("BoolValue") or obj:IsA("IntValue") or obj:IsA("NumberValue") or obj:IsA("StringValue") then
                        inspectNameValue(obj.Name, obj.Value)
                    end
                end
            end
        end
    end
    if positive then return true end
    if negative then return false end
    return nil
end

function Q.ThirdSeaPortals.tp3NoticePortalDenied()
    local now = tick()
    if now < (Q.ThirdSeaPortals.denialSeenUntil or 0) then return true end
    if now - (Q.ThirdSeaPortals.lastDenialScan or 0) < 2.5 then return false end
    Q.ThirdSeaPortals.lastDenialScan = now
    local pg = LocalPlayer and LocalPlayer:FindFirstChild("PlayerGui")
    if not pg then return false end
    local scanned = 0
    local ok, descendants = pcall(function() return pg:GetDescendants() end)
    if not ok then return false end
    for _, obj in ipairs(descendants) do
        if obj:IsA("TextLabel") or obj:IsA("TextButton") then
            scanned = scanned + 1
            if scanned > 1400 then break end
            local textValue = Q.ThirdSeaPortals.tp3Lower(obj.Text)
            if string.find(textValue, "cannot access this portal yet", 1, true)
                or string.find(textValue, "you must defeat rip_indra", 1, true)
                or string.find(textValue, "defeat rip indra to use", 1, true) then
                Q.ThirdSeaPortals.denialSeenUntil = now + 45
                Q.ThirdSeaPortals.status = "Portal khóa: yêu cầu hạ rip_indra trước"
                _G.MinhHubThirdSeaPortalStatus = Q.ThirdSeaPortals.status
                return true
            end
        end
    end
    return false
end

function Q.ThirdSeaPortals.tp3PortalPosition(obj)
    local ok, pos = pcall(function()
        if obj:IsA("BasePart") then return obj.Position end
        if obj:IsA("Model") then return obj:GetPivot().Position end
        if obj:IsA("Folder") then
            local part = obj:FindFirstChildWhichIsA("BasePart", true)
            return part and part.Position or nil
        end
        return nil
    end)
    return ok and pos or nil
end

function Q.ThirdSeaPortals.tp3IsExplicitlyLocked(obj)
    local function checkAttributes(inst)
        local ok, attrs = pcall(function() return inst:GetAttributes() end)
        if not ok or type(attrs) ~= "table" then return false end
        for key, value in pairs(attrs) do
            local k = Q.ThirdSeaPortals.tp3Lower(key):gsub("[^%w]", "")
            if (k == "locked" or k == "islocked" or k == "disabled" or k == "isdisabled") and value == true then return true end
            if (k == "open" or k == "isopen" or k == "unlocked" or k == "isenabled" or k == "active") and value == false then return true end
            if (k == "state" or k == "status") and type(value) == "string" then
                local v = Q.ThirdSeaPortals.tp3Lower(value)
                if string.find(v, "locked", 1, true) or string.find(v, "closed", 1, true) or string.find(v, "disabled", 1, true) then return true end
            end
        end
        return false
    end
    local node = obj
    local depth = 0
    while node and depth < 5 do
        if checkAttributes(node) then return true end
        local nm = Q.ThirdSeaPortals.tp3Lower(node.Name)
        if string.find(nm, "lockedportal", 1, true) or string.find(nm, "closedportal", 1, true) or string.find(nm, "disabledportal", 1, true) then
            return true
        end
        if node:IsA("BoolValue") then
            if (nm == "locked" or nm == "islocked" or nm == "disabled" or nm == "isdisabled") and node.Value == true then return true end
            if (nm == "open" or nm == "isopen" or nm == "unlocked" or nm == "isenabled" or nm == "active") and node.Value == false then return true end
        elseif node:IsA("StringValue") and (nm == "state" or nm == "status") then
            local v = Q.ThirdSeaPortals.tp3Lower(node.Value)
            if string.find(v, "locked", 1, true) or string.find(v, "closed", 1, true) or string.find(v, "disabled", 1, true) then return true end
        end
        node = node.Parent
        depth = depth + 1
    end
    local okD, desc = pcall(function() return obj:GetDescendants() end)
    if okD then
        for _, child in ipairs(desc) do
            if checkAttributes(child) then return true end
            local nm = Q.ThirdSeaPortals.tp3Lower(child.Name)
            if child:IsA("BoolValue") then
                if (nm == "locked" or nm == "islocked" or nm == "disabled" or nm == "isdisabled") and child.Value == true then return true end
                if (nm == "open" or nm == "isopen" or nm == "unlocked" or nm == "isenabled" or nm == "active") and child.Value == false then return true end
            elseif child:IsA("StringValue") and (nm == "state" or nm == "status") then
                local v = Q.ThirdSeaPortals.tp3Lower(child.Value)
                if string.find(v, "locked", 1, true) or string.find(v, "closed", 1, true) or string.find(v, "disabled", 1, true) then return true end
            end
        end
    end
    return false
end

function Q.ThirdSeaPortals.tp3PortalLooksActive(obj, trigger)
    if not obj or not obj.Parent or Q.ThirdSeaPortals.tp3IsExplicitlyLocked(obj) then return false end
    local activeFx, touchPart, visiblePart = false, false, false
    local function inspect(inst)
        if inst:IsA("ParticleEmitter") or inst:IsA("Beam") or inst:IsA("Trail")
            or inst:IsA("PointLight") or inst:IsA("SpotLight") or inst:IsA("SurfaceLight") then
            if inst.Enabled then activeFx = true end
        elseif inst:IsA("BasePart") then
            if inst.CanTouch then touchPart = true end
            if inst.Transparency < 0.99 or inst.Material == Enum.Material.Neon or inst.Material == Enum.Material.ForceField then
                visiblePart = true
            end
        end
    end
    inspect(obj)
    local ok, desc = pcall(function() return obj:GetDescendants() end)
    if ok then for _, inst in ipairs(desc) do inspect(inst) end end
    if trigger and trigger.Parent and trigger.CanTouch then touchPart = true end
    -- A named portal object plus a visible/touchable column (or enabled portal FX) is
    -- treated as active. Explicit Locked/Closed/Disabled markers always override this.
    return (visiblePart and touchPart) or activeFx
end

function Q.ThirdSeaPortals.tp3Metadata(obj)
    local bits, node, depth = {}, obj, 0
    while node and depth < 4 do
        bits[#bits + 1] = tostring(node.Name)
        local ok, attrs = pcall(function() return node:GetAttributes() end)
        if ok and type(attrs) == "table" then
            for k, v in pairs(attrs) do
                if type(v) == "string" or type(v) == "boolean" then
                    bits[#bits + 1] = tostring(k) .. " " .. tostring(v)
                end
            end
        end
        if node.Name == "Map" then break end
        node, depth = node.Parent, depth + 1
    end
    local ok, desc = pcall(function() return obj:GetDescendants() end)
    if ok then
        local n = 0
        for _, child in ipairs(desc) do
            if child:IsA("TextLabel") or child:IsA("TextButton") then
                bits[#bits + 1] = tostring(child.Text)
                n = n + 1
                if n >= 8 then break end
            end
        end
    end
    return Q.ThirdSeaPortals.tp3Lower(table.concat(bits, " "))
end

function Q.ThirdSeaPortals.tp3TriggerPart(obj, pos)
    if not obj or not pos then return nil end
    if obj:IsA("BasePart") then return obj end

    local best, bestScore
    local ok, desc = pcall(function() return obj:GetDescendants() end)
    if not ok then return nil end
    for _, child in ipairs(desc) do
        if child:IsA("BasePart") then
            local dXZ = Q.ThirdSeaPortals.tp3DistanceXZ(child.Position, pos)
            local dY = math.abs(child.Position.Y - pos.Y)
            local widest = math.max(child.Size.X, child.Size.Z)
            local thinnest = math.min(child.Size.X, child.Size.Z)
            local isFlatPad = widest >= 4 and child.Size.Y <= math.max(3, thinnest * 0.45)
            -- Ưu tiên bệ phẳng có thể chạm thay vì cột sáng cao ở giữa portal.
            local score = dXZ * 2 + dY * 0.18
                + (child.CanTouch and -24 or 22)
                + (child.Transparency >= 1 and 18 or 0)
                + (child.CanCollide and -3 or 0)
            if isFlatPad then score = score - 65 end
            if child.Size.Y > widest * 1.2 then score = score + 55 end
            if dXZ <= 35 and (not bestScore or score < bestScore) then
                best, bestScore = child, score
            end
        end
    end
    return best
end

-- Điểm đứng khi vào portal: ưu tiên mặt trên của bệ phẳng ở chân cổng.
-- Nếu map không có bệ phẳng nhận diện được, hạ điểm tiếp cận xuống chân trigger cao.
function Q.ThirdSeaPortals.tp3StandPosition(portal)
    if not portal or not portal.position then return nil end
    local anchor = portal.position
    local obj = portal.instance
    local parts = {}
    if obj and obj.Parent then
        if obj:IsA("BasePart") then
            parts[#parts + 1] = obj
        else
            local ok, desc = pcall(function() return obj:GetDescendants() end)
            if ok then
                for _, child in ipairs(desc) do
                    if child:IsA("BasePart") then parts[#parts + 1] = child end
                end
            end
        end
    end

    local best, bestScore
    for _, part in ipairs(parts) do
        local dXZ = Q.ThirdSeaPortals.tp3DistanceXZ(part.Position, anchor)
        local widest = math.max(part.Size.X, part.Size.Z)
        local thinnest = math.min(part.Size.X, part.Size.Z)
        local flatPad = widest >= 4 and part.Size.Y <= math.max(3, thinnest * 0.45)
        if flatPad and dXZ <= 28 and math.abs(part.Position.Y - anchor.Y) <= 120 then
            -- Ưu tiên mặt phẳng thấp nhất gần tâm X/Z của cổng.
            local score = part.Position.Y + dXZ * 0.06
                + (part.Transparency >= 1 and 2.5 or 0)
                + (part.CanTouch and -1.0 or 0)
            if not bestScore or score < bestScore then
                best, bestScore = part, score
            end
        end
    end

    if best then
        -- HumanoidRootPart nằm gần mặt bệ, không đặt giữa cột sáng.
        return Vector3.new(best.Position.X, best.Position.Y + best.Size.Y * 0.5 + 2.0, best.Position.Z)
    end

    local trigger = portal.trigger
    if trigger and trigger.Parent then
        local widest = math.max(trigger.Size.X, trigger.Size.Z)
        if trigger.Size.Y >= 8 and trigger.Size.Y > widest * 1.2 then
            return Vector3.new(trigger.Position.X, trigger.Position.Y - trigger.Size.Y * 0.5 + 2.0, trigger.Position.Z)
        end
        if trigger.Size.Y <= math.max(3, math.min(trigger.Size.X, trigger.Size.Z) * 0.45) then
            return Vector3.new(trigger.Position.X, trigger.Position.Y + trigger.Size.Y * 0.5 + 2.0, trigger.Position.Z)
        end
    end
    return Vector3.new(anchor.X, anchor.Y + 2.0, anchor.Z)
end

function Q.ThirdSeaPortals.tp3CollectPortals(islandName, forceRefresh)
    local now = tick()
    local cache = Q.ThirdSeaPortals.cache[islandName]
    if not forceRefresh and cache and now - (cache.at or 0) < 2.0 then
        local valid = true
        for _, c in ipairs(cache.items) do
            -- Recheck cached instances so a streamed-out or locked portal is never reused.
            if not c.instance or not c.instance.Parent
                or Q.ThirdSeaPortals.tp3IsExplicitlyLocked(c.instance)
                or not Q.ThirdSeaPortals.tp3PortalLooksActive(c.instance, c.trigger) then
                valid = false
                break
            end
        end
        if valid then return cache.items end
    end
    local info = Q.ThirdSeaPortals.hubs[islandName]
    if not info then return {} end
    if Q.ThirdSeaPortals.tp3NoticePortalDenied() then
        Q.ThirdSeaPortals.status = "Portal khóa (thông báo game) — bay đường thường"
        _G.MinhHubThirdSeaPortalStatus = Q.ThirdSeaPortals.status
        Q.ThirdSeaPortals.cache[islandName] = {at = now, items = {}}
        return {}
    end
    local knownUnlock = Q.ThirdSeaPortals.tp3ReadUnlockFlag()
    if knownUnlock == false then
        Q.ThirdSeaPortals.status = "Portal chưa mở (chưa hạ rip_indra) — bay đường thường"
        _G.MinhHubThirdSeaPortalStatus = Q.ThirdSeaPortals.status
        Q.ThirdSeaPortals.cache[islandName] = {at = now, items = {}}
        return {}
    end
    -- knownUnlock == true hoặc nil: quét portal hoạt động trên map
    local map = workspace:FindFirstChild("Map")
    if not map then return {} end
    local found = {}
    local ok, desc = pcall(function() return map:GetDescendants() end)
    if not ok then return {} end
    for _, obj in ipairs(desc) do
        local allowedClass = obj:IsA("BasePart") or obj:IsA("Model") or obj:IsA("Folder")
        local nm = Q.ThirdSeaPortals.tp3Lower(obj.Name)
        local namedPortal = string.find(nm, "portal", 1, true) ~= nil or string.find(nm, "teleport", 1, true) ~= nil
        if allowedClass and namedPortal then
            local pos = Q.ThirdSeaPortals.tp3PortalPosition(obj)
            if pos and Q.ThirdSeaPortals.tp3DistanceXZ(pos, info.portal) <= (islandName == "Castle on the Sea" and 520 or 330)
                and math.abs(pos.Y - info.portal.Y) <= 520 then
                local trigger = Q.ThirdSeaPortals.tp3TriggerPart(obj, pos)
                if Q.ThirdSeaPortals.tp3PortalLooksActive(obj, trigger) then
                    local existing
                    for _, c in ipairs(found) do
                        if (c.position - pos).Magnitude <= 12 then existing = c; break end
                    end
                    if existing then
                        if obj:IsA("Model") or obj:IsA("Folder") then
                            existing.instance = obj
                            existing.trigger = trigger or existing.trigger
                        end
                        existing.meta = existing.meta .. " " .. Q.ThirdSeaPortals.tp3Metadata(obj)
                    else
                        found[#found + 1] = {
                            instance = obj,
                            trigger = trigger,
                            position = pos,
                            meta = Q.ThirdSeaPortals.tp3Metadata(obj),
                        }
                    end
                end
            end
        end
    end
    Q.ThirdSeaPortals.cache[islandName] = {at = now, items = found}
    if #found == 0 then
        Q.ThirdSeaPortals.status = "Chưa xác minh portal hoạt động tại " .. islandName .. "; bỏ qua cổng"
    else
        Q.ThirdSeaPortals.status = "Đã quét thấy " .. tostring(#found) .. " portal hoạt động tại " .. islandName
    end
    _G.MinhHubThirdSeaPortalStatus = Q.ThirdSeaPortals.status
    return found
end

function Q.ThirdSeaPortals.tp3PickCastlePortal(targetIsland)
    local portals = Q.ThirdSeaPortals.tp3CollectPortals("Castle on the Sea", false)
    if #portals == 0 then return nil end
    local target = Q.ThirdSeaPortals.tp3Lower(targetIsland)
    for _, p in ipairs(portals) do
        if target == "hydra island" and string.find(p.meta, "hydra", 1, true) then return p end
        if target == "floating turtle" and (string.find(p.meta, "mansion", 1, true)
            or string.find(p.meta, "floating turtle", 1, true) or string.find(p.meta, "turtle", 1, true)) then return p end
    end
    -- Nếu tên/nhãn của model không nói rõ đích, chỉ dùng thứ tự trái-giữa-phải
    -- khi đã quét được đủ 3 portal ở Castle. Portal trái màu cam đi Tiki Outpost,
    -- portal giữa đi Mansion/Floating Turtle, portal phải đi Hydra Island.
    if #portals < 3 then return nil end
    local right = Vector3.new(1, 0, 0)
    local map = workspace:FindFirstChild("Map")
    local castleModel = map and (map:FindFirstChild("Boat Castle") or map:FindFirstChild("Castle on the Sea"))
    if castleModel then
        local ok, cf = pcall(function() return castleModel:GetPivot() end)
        if ok and cf then right = cf.RightVector end
    end
    local spreadX, spreadZ = 0, 0
    local minX, maxX, minZ, maxZ = math.huge, -math.huge, math.huge, -math.huge
    for _, p in ipairs(portals) do
        minX, maxX = math.min(minX, p.position.X), math.max(maxX, p.position.X)
        minZ, maxZ = math.min(minZ, p.position.Z), math.max(maxZ, p.position.Z)
    end
    spreadX, spreadZ = maxX - minX, maxZ - minZ
    if spreadX > spreadZ and math.abs(right.X) < 0.35 then right = Vector3.new(1, 0, 0)
    elseif spreadZ > spreadX and math.abs(right.Z) < 0.35 then right = Vector3.new(0, 0, 1) end
    table.sort(portals, function(a, b)
        return (a.position:Dot(right)) < (b.position:Dot(right))
    end)
    if target == "floating turtle" then return portals[2] end
    if target == "hydra island" then return portals[#portals] end
    return nil
end

function Q.ThirdSeaPortals.findEntry(fromIsland, targetIsland, forceRefresh)
    if fromIsland == "Castle on the Sea" then
        return Q.ThirdSeaPortals.tp3PickCastlePortal(targetIsland)
    end
    if fromIsland ~= "Floating Turtle" and fromIsland ~= "Hydra Island" then return nil end
    local items = Q.ThirdSeaPortals.tp3CollectPortals(fromIsland, forceRefresh == true)
    if #items == 0 then return nil end
    -- The one portal on Mansion/Floating Turtle and the one at Hydra return to Castle.
    local best, bestScore
    local anchor = Q.ThirdSeaPortals.hubs[fromIsland].portal
    for _, item in ipairs(items) do
        local score = Q.ThirdSeaPortals.tp3DistanceXZ(item.position, anchor)
        if not bestScore or score < bestScore then best, bestScore = item, score end
    end
    return best
end

-- Xây tuyến rõ ràng giữa ba khu vực. Floating Turtle <-> Hydra đi qua Castle;
-- mỗi chặng được xác minh ngay trước khi tiếp cận để hỗ trợ map stream theo khoảng cách.
function Q.ThirdSeaPortals.buildRoute(fromIsland, targetIsland)
    if not fromIsland or not targetIsland or fromIsland == targetIsland then return nil end
    if fromIsland == "Castle on the Sea" then
        return {targetIsland}
    elseif targetIsland == "Castle on the Sea" then
        return {"Castle on the Sea"}
    end
    return {"Castle on the Sea", targetIsland}
end

function Q.ThirdSeaPortals.makePlan(fromPos, targetPos)
    if not World3 or _G.__MHThirdSeaPortalBypass then return nil end
    local fromIsland = Q.ThirdSeaPortals.classify(fromPos)
    local targetIsland = Q.ThirdSeaPortals.classify(targetPos)
    if not fromIsland or not targetIsland or fromIsland == targetIsland then return nil end

    local route = Q.ThirdSeaPortals.buildRoute(fromIsland, targetIsland)
    if not route then return nil end

    local entries = {}
    local current = fromIsland
    for index, nextIsland in ipairs(route) do
        local edgeKey = current .. ">" .. nextIsland
        local entry
        -- Mô hình/map của các đảo xa có thể chưa được stream vào Workspace.
        -- Bắt buộc xác minh chặng đầu tại đảo hiện tại; các chặng sau sẽ quét lại
        -- khi đã tới đảo trung chuyển, không loại cả tuyến chỉ vì map xa chưa tải.
        if tick() >= (Q.ThirdSeaPortals.deniedUntil[edgeKey] or 0) then
            entry = Q.ThirdSeaPortals.findEntry(current, nextIsland, false)
        end
        if index == 1 and not entry then
            Q.ThirdSeaPortals.status = "Chưa xác minh cổng " .. current .. " → " .. nextIsland .. "; không bay tới cổng"
            _G.MinhHubThirdSeaPortalStatus = Q.ThirdSeaPortals.status
            return nil
        end
        entries[#entries + 1] = {from = current, target = nextIsland, portal = entry}
        current = nextIsland
    end

    if current ~= targetIsland or #entries == 0 then return nil end
    Q.ThirdSeaPortals.status = "Đã xác minh cổng đầu; các chặng tiếp theo sẽ quét lại tại đảo trung chuyển"
    _G.MinhHubThirdSeaPortalStatus = Q.ThirdSeaPortals.status
    return {from = fromIsland, target = targetIsland, route = route, entries = entries, firstEntry = entries[1].portal}
end

function Q.ThirdSeaPortals.tp3GetRoot(fallback)
    local char = LocalPlayer and LocalPlayer.Character
    local root = char and char:FindFirstChild("HumanoidRootPart")
    if root and root.Parent then return root end
    return fallback and fallback.Parent and fallback or nil
end

function Q.ThirdSeaPortals.tp3MoveRootTo(targetPos, speed, active)
    local started = tick()
    local root = Q.ThirdSeaPortals.tp3GetRoot(nil)
    if not root then return false end
    local spd = math.clamp(tonumber(speed) or 190, 70, 360)
    while tick() - started < 85 do
        if active and not active() then return false end
        root = Q.ThirdSeaPortals.tp3GetRoot(root)
        if not root then return false end
        local delta = targetPos - root.Position
        local dist = delta.Magnitude
        if dist <= 3 then
            root.AssemblyLinearVelocity = Vector3.zero
            root.AssemblyAngularVelocity = Vector3.zero
            return true
        end
        local dt = math.min(RunService.Heartbeat:Wait(), 0.1)
        if active and not active() then return false end
        root = Q.ThirdSeaPortals.tp3GetRoot(root)
        if not root then return false end
        delta = targetPos - root.Position
        dist = delta.Magnitude
        if dist <= 3 then return true end
        local step = math.min(dist, spd * dt)
        local nextPos = root.Position + delta.Unit * step
        local flat = Vector3.new(delta.X, 0, delta.Z)
        local look = flat.Magnitude > 0.05 and (nextPos + flat.Unit) or (nextPos + root.CFrame.LookVector)
        root.CFrame = CFrame.new(nextPos, look)
        root.AssemblyLinearVelocity = Vector3.zero
        root.AssemblyAngularVelocity = Vector3.zero
        local character = root.Parent
        if character then
            for _, part in ipairs(character:GetChildren()) do
                if part:IsA("BasePart") and part.CanCollide then part.CanCollide = false end
            end
        end
    end
    return false
end

function Q.ThirdSeaPortals.tp3TouchPortal(portal, standPos)
    local root = Q.ThirdSeaPortals.tp3GetRoot(nil)
    local part = portal and portal.trigger
    if not root or not part or not part.Parent then return false end
    -- Không đặt HRP vào Position của cột portal (thường nằm cao giữa luồng sáng).
    -- Giữ nhân vật sát mặt bệ rồi mới chạm trigger.
    local safePos = standPos or Q.ThirdSeaPortals.tp3StandPosition(portal)
    if not safePos then return false end
    root.CFrame = CFrame.new(safePos)
    root.AssemblyLinearVelocity = Vector3.zero
    root.AssemblyAngularVelocity = Vector3.zero
    local touchFn = firetouchinterest
    if type(touchFn) == "function" then
        pcall(function() touchFn(root, part, 0) end)
        task.wait(0.12)
        pcall(function() touchFn(root, part, 1) end)
    end
    return true
end

function Q.ThirdSeaPortals.execute(initialRoot, goalCF, speed, active, plan)
    if not plan or not goalCF or type(plan.entries) ~= "table" then return false end

    for _, hop in ipairs(plan.entries) do
        if active and not active() then return false end
        local root = Q.ThirdSeaPortals.tp3GetRoot(initialRoot)
        if not root then return false end

        local here = Q.ThirdSeaPortals.classify(root.Position)
        if here == hop.target then
            -- Already arrived at this hop's destination; continue with the next hop.
            continue
        end
        if here ~= hop.from then
            Q.ThirdSeaPortals.status = "Vị trí đổi giữa hành trình (đang ở " .. tostring(here) .. "); hủy tuyến portal an toàn"
            _G.MinhHubThirdSeaPortalStatus = Q.ThirdSeaPortals.status
            return false
        end

        local portal = hop.portal
        local usable = portal and portal.instance and portal.instance.Parent
            and not Q.ThirdSeaPortals.tp3IsExplicitlyLocked(portal.instance)
            and Q.ThirdSeaPortals.tp3PortalLooksActive(portal.instance, portal.trigger)
        if not usable then
            -- Portal may stream out or change state after preflight; rescan before approaching it.
            portal = Q.ThirdSeaPortals.findEntry(hop.from, hop.target, true)
        end
        if not portal then
            Q.ThirdSeaPortals.status = "Không thấy cổng " .. hop.from .. " → " .. hop.target .. "; không bay tới cổng, chuyển sang đường bay thường"
            _G.MinhHubThirdSeaPortalStatus = Q.ThirdSeaPortals.status
            if hop.from == plan.from then
                -- Không thấy cổng vật lý (chưa stream / đổi tên) -> thử đi bằng remote requestEntrance như bấm cổng.
                local okFb, fbOk = pcall(Q.ThirdSeaPortals.remoteFallback, hop.from, hop.target, speed, active)
                local rr = Q.ThirdSeaPortals.tp3GetRoot(initialRoot)
                if okFb and fbOk and rr and Q.ThirdSeaPortals.classify(rr.Position) == hop.target then
                    Q.ThirdSeaPortals.cache = {}
                    Q.ThirdSeaPortals.status = "Đã qua cổng bằng remote: " .. hop.target
                    _G.MinhHubThirdSeaPortalStatus = Q.ThirdSeaPortals.status
                    continue
                end
                return false
            end
            -- Chặng đầu đã qua cổng, nhưng portal ở đảo trung chuyển có thể chưa tải
            -- hoặc chưa mở. Không tiếp cận cổng đó; dùng đường bay thường tới đích.
            local directOk = Q.ThirdSeaPortals.tp3MoveRootTo(goalCF.Position, speed, active)
            local directRoot = Q.ThirdSeaPortals.tp3GetRoot(initialRoot)
            if directOk and directRoot then
                directRoot.CFrame = goalCF
                directRoot.AssemblyLinearVelocity = Vector3.zero
                directRoot.AssemblyAngularVelocity = Vector3.zero
            end
            return directOk
        end

        Q.ThirdSeaPortals.status = "Cổng đã xác minh; đang vào " .. hop.from .. " → " .. hop.target
        _G.MinhHubThirdSeaPortalStatus = Q.ThirdSeaPortals.status
        local standPos = Q.ThirdSeaPortals.tp3StandPosition(portal)
        if not standPos then
            Q.ThirdSeaPortals.status = "Không xác định được mặt đứng an toàn của portal; hủy chặng"
            _G.MinhHubThirdSeaPortalStatus = Q.ThirdSeaPortals.status
            return false
        end
        if not Q.ThirdSeaPortals.tp3MoveRootTo(standPos, speed, active) then return false end
        if active and not active() then return false end

        -- Verify once more at the portal; do not trigger it if it just became locked/inactive.
        if not portal.instance or not portal.instance.Parent
            or Q.ThirdSeaPortals.tp3IsExplicitlyLocked(portal.instance)
            or not Q.ThirdSeaPortals.tp3PortalLooksActive(portal.instance, portal.trigger) then
            Q.ThirdSeaPortals.status = "Portal đổi trạng thái khi đang tiếp cận; không kích hoạt"
            _G.MinhHubThirdSeaPortalStatus = Q.ThirdSeaPortals.status
            Q.ThirdSeaPortals.cache[hop.from] = nil
            return false
        end
        if not Q.ThirdSeaPortals.tp3TouchPortal(portal, standPos) then return false end

        local deadline = tick() + 15
        local arrivedIsland
        local retouches, lastTouchAt = 0, tick()
        while tick() < deadline do
            if active and not active() then return false end
            local r = Q.ThirdSeaPortals.tp3GetRoot(initialRoot)
            if not r then return false end
            local nowIsland = Q.ThirdSeaPortals.classify(r.Position)
            -- Chạm 1 lần có thể không đủ (server chưa nhận / lệch vùng kích hoạt): chạm lại mỗi 2s, tối đa 4 lần.
            if nowIsland == hop.from and retouches < 4 and tick() - lastTouchAt >= 2 then
                retouches = retouches + 1
                lastTouchAt = tick()
                Q.ThirdSeaPortals.status = "Portal chưa phản hồi - chạm lại lần " .. retouches
                _G.MinhHubThirdSeaPortalStatus = Q.ThirdSeaPortals.status
                pcall(Q.ThirdSeaPortals.tp3TouchPortal, portal, standPos)
            end
            if nowIsland == hop.target then
                arrivedIsland = nowIsland
                break
            end
            if nowIsland and nowIsland ~= hop.from and nowIsland ~= hop.target then
                break -- Server moved us to an unexpected hub; never continue a stale route.
            end
            task.wait(0.12)
        end

        if arrivedIsland ~= hop.target then
            -- Dự phòng cuối: gọi remote requestEntrance của game (giống bấm cổng) rồi chờ thêm 6s.
            Q.ThirdSeaPortals.status = "Chạm cổng không qua được - thử remote requestEntrance"
            _G.MinhHubThirdSeaPortalStatus = Q.ThirdSeaPortals.status
            pcall(function() Q.ThirdSeaPortals.remoteFallback(hop.from, hop.target, speed, active) end)
            local t2 = tick() + 6
            while tick() < t2 do
                if active and not active() then return false end
                local r2 = Q.ThirdSeaPortals.tp3GetRoot(initialRoot)
                if r2 and Q.ThirdSeaPortals.classify(r2.Position) == hop.target then arrivedIsland = hop.target break end
                task.wait(0.15)
            end
        end

        if arrivedIsland ~= hop.target then
            local edgeKey = hop.from .. ">" .. hop.target
            Q.ThirdSeaPortals.deniedUntil[edgeKey] = tick() + 30
            Q.ThirdSeaPortals.status = "Portal không xác nhận chuyển đúng đảo; tạm dừng thử lại tuyến này"
            _G.MinhHubThirdSeaPortalStatus = Q.ThirdSeaPortals.status
            Q.ThirdSeaPortals.cache = {}
            return false
        end

        Q.ThirdSeaPortals.cache = {} -- map may stream again after teleport
        Q.ThirdSeaPortals.status = "Đã qua portal: " .. hop.target
        _G.MinhHubThirdSeaPortalStatus = Q.ThirdSeaPortals.status
    end

    if active and not active() then return false end
    local finalRoot = Q.ThirdSeaPortals.tp3GetRoot(initialRoot)
    if not finalRoot then return false end
    local finalIsland = Q.ThirdSeaPortals.classify(finalRoot.Position)
    if finalIsland ~= plan.target then
        Q.ThirdSeaPortals.status = "Chưa đứng đúng đảo đích; hủy bay tiếp để tránh xuyên map"
        _G.MinhHubThirdSeaPortalStatus = Q.ThirdSeaPortals.status
        return false
    end

    Q.ThirdSeaPortals.status = "Đã qua đủ portal; đang bay tới mục tiêu"
    _G.MinhHubThirdSeaPortalStatus = Q.ThirdSeaPortals.status
    local reached = Q.ThirdSeaPortals.tp3MoveRootTo(goalCF.Position, speed, active)
    finalRoot = Q.ThirdSeaPortals.tp3GetRoot(initialRoot)
    if reached and finalRoot then
        finalRoot.CFrame = goalCF
        finalRoot.AssemblyLinearVelocity = Vector3.zero
        finalRoot.AssemblyAngularVelocity = Vector3.zero
        Q.ThirdSeaPortals.status = "Đã đến mục tiêu sau khi qua portal"
        _G.MinhHubThirdSeaPortalStatus = Q.ThirdSeaPortals.status
    end
    return reached
end

-- Fishman Island (Sea 1), Cursed Ship (Sea 2) và Submerged Island (Sea 3)
-- cần bước vào bằng remote đặc biệt. Với Submerged Island, script tự
-- tới khu Submarine Worker ở Tiki Outpost rồi gọi "TravelToSubmergedIsland"
-- (tương đương bấm Yes trong hộp thoại).
function Q.enterIfNeeded(hrp, pos, sourceKey, targetName)
    if not hrp or not pos then return false end

    -- =========================================================
    -- SEA 2: CURSED SHIP SHARED TRANSIT COORDINATOR
    -- Các hệ thống gọi Q.enterIfNeeded đều dùng chung luồng này:
    -- Auto Level/Quest, farm mục tiêu/Boss, Material, Auto Chest và Auto Pickup Fruit.
    -- Điểm (-6500.94, 87.60, -123.19) là mốc phía Graveyard do người dùng cung cấp;
    -- requestEntrance cần tọa độ cổng hợp lệ riêng ở mỗi đầu.
    -- =========================================================
    if World2 then
        local shipEntrance = Vector3.new(923.21252441406, 126.9760055542, 32852.83203125)
        -- Điểm requestEntrance phía Graveyard (tọa độ remote chuẩn của lối ngoài).
        local graveyardExitRemote = Vector3.new(-6508.5581054688, 5000.034996032715, -132.83953857422)
        -- Mốc mặt đất chính xác theo người dùng cung cấp, dùng để kiểm tra/log vị trí thoát.
        local graveyardExitAnchor = Vector3.new(-6500.94, 87.60, -123.19)
        -- Điểm cửa thoát BÊN TRONG Thuyền Ma (do người dùng cung cấp): phải bay tới đây trước rồi mới requestEntrance để ra ngoài.
        local shipExitAnchor = Vector3.new(922.90, 128.40, 32841.96)

        local forceShipTarget = string.find(string.lower(tostring(targetName or "")), "cursed captain", 1, true) ~= nil
        local targetInShip, targetSidePending = Q.getStableCursedShipTargetSide(pos, sourceKey, forceShipTarget)
        local playerInShip = Q.isCursedShipPosition(hrp.Position)
        Q.CursedShipTransit = Q.CursedShipTransit or {
            phase = "idle", direction = nil, nextAttemptAt = 0, attempts = 0
        }
        local transit = Q.CursedShipTransit

        -- Vị trí mục tiêu vừa đổi phía: chờ xác nhận 0,55 giây, không gọi cổng và không bay xuyên map.
        if targetSidePending then
            transit.phase = "confirming-target-side"
            return true
        end

        -- Nếu người chơi và mục tiêu cùng phía cổng thì không can thiệp đường bay.
        if targetInShip == playerInShip then
            transit.phase = playerInShip and "inside" or "outside"
            transit.direction = nil
            transit.nextAttemptAt = 0
            transit.attempts = 0
        else
            local direction = targetInShip and "enter" or "exit"
            local now = tick()
            if now < (transit.nextAttemptAt or 0) then
                return true
            end

            if transit.direction ~= direction then
                transit.direction = direction
                transit.attempts = 0
            end
            transit.phase = direction == "enter" and "entering" or "exiting"
            transit.nextAttemptAt = now + 5

            local commF = getCommF()
            if not commF then
                transit.phase = "waiting-remote"
                transit.nextAttemptAt = now + 1.5
                Q.qlog("Cursed Ship: chưa tìm thấy CommF_, sẽ thử lại")
                return true
            end

            -- Khi vào Thuyền Ma, BAY ĐẾN cổng phía Graveyard do người dùng cung cấp trước.
            -- Không gọi requestEntrance ngay từ vị trí bất kỳ; sau khi đến gần cổng mới yêu cầu chuyển khu.
            if direction == "enter" then
                local liveChar = LocalPlayer.Character
                local liveRoot = liveChar and liveChar:FindFirstChild("HumanoidRootPart")
                if not liveRoot then
                    transit.phase = "waiting-character"
                    transit.nextAttemptAt = tick() + 1
                    return true
                end
                local gateDistance = (liveRoot.Position - graveyardExitAnchor).Magnitude
                if gateDistance > 85 then
                    transit.phase = "flying-to-graveyard-gate"
                    Q.qlog("Sea 2 Level 1250+: đang bay tới cổng Thuyền Ma ở Graveyard", graveyardExitAnchor)
                    local okFly, flyErr = pcall(function()
                        flyTo(CFrame.new(graveyardExitAnchor + Vector3.new(0, 5, 0)), math.max(flySpeed or 190, 220), function()
                            local currentChar = LocalPlayer.Character
                            local currentRoot = currentChar and currentChar:FindFirstChild("HumanoidRootPart")
                            return currentRoot ~= nil and (
                                autoFarmEnabled
                                or autoFarmMaterialEnabled
                                or autoChestEnabled
                                or _G.FruitPickupBusy == true
                                or _G.AutoFarm == true
                                or _G.BuyMeleeActive == true
                            )
                        end)
                    end)
                    if not okFly then
                        transit.phase = "retry-enter-flight"
                        transit.attempts = (transit.attempts or 0) + 1
                        transit.nextAttemptAt = tick() + math.min(6, 1.5 + transit.attempts * 1.25)
                        Q.qlog("Cursed Ship: lỗi khi bay tới cổng", tostring(flyErr))
                        return true
                    end
                    local afterChar = LocalPlayer.Character
                    local afterRoot = afterChar and afterChar:FindFirstChild("HumanoidRootPart")
                    if not afterRoot or (afterRoot.Position - graveyardExitAnchor).Magnitude > 130 then
                        transit.phase = "retry-enter-flight"
                        transit.nextAttemptAt = tick() + 1.5
                        Q.qlog("Cursed Ship: chưa đến sát cổng Graveyard; sẽ thử lại")
                        return true
                    end
                    hrp = afterRoot
                    task.wait(0.35)
                end
            end

            -- THOÁT Thuyền Ma: bay tới cửa thoát (922.90, 128.40, 32841.96) trước, tới sát mới gọi requestEntrance.
            -- Áp dụng chung cho: mua melee, farm nguyên liệu, farm boss, auto chest và nhặt trái.
            if direction == "exit" then
                local liveChar = LocalPlayer.Character
                local liveRoot = liveChar and liveChar:FindFirstChild("HumanoidRootPart")
                if not liveRoot then
                    transit.phase = "waiting-character"
                    transit.nextAttemptAt = tick() + 1
                    return true
                end
                if (liveRoot.Position - shipExitAnchor).Magnitude > 25 then
                    transit.phase = "flying-to-ship-exit"
                    Q.qlog("Thuyền Ma: đang bay tới cửa thoát", shipExitAnchor)
                    local okFly, flyErr = pcall(function()
                        flyTo(CFrame.new(shipExitAnchor), math.max(flySpeed or 190, 220), function()
                            local currentRoot = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
                            return currentRoot ~= nil and (
                                autoFarmEnabled
                                or autoFarmMaterialEnabled
                                or autoChestEnabled
                                or _G.FruitPickupBusy == true
                                or _G.AutoPickupFruit == true
                                or _G.AutoFarm == true
                                or _G.BuyMeleeActive == true
                            )
                        end)
                    end)
                    local afterRoot = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
                    if not okFly or not afterRoot or (afterRoot.Position - shipExitAnchor).Magnitude > 40 then
                        transit.phase = "retry-exit-flight"
                        transit.attempts = (transit.attempts or 0) + 1
                        transit.nextAttemptAt = tick() + 1.5
                        Q.qlog("Thuyền Ma: chưa tới sát cửa thoát; sẽ thử lại", okFly and "" or tostring(flyErr))
                        return true
                    end
                    hrp = afterRoot
                    task.wait(0.35)
                end
            end

            local requestedEntrance = targetInShip and shipEntrance or graveyardExitRemote
            Q.qlog(
                direction == "enter" and "Sea 2: đã tới cổng Graveyard, đang vào Thuyền Ma" or "Sea 2: đang thoát Thuyền Ma",
                direction == "enter" and graveyardExitAnchor or graveyardExitAnchor
            )

            local okEntrance, entranceErr = pcall(function()
                commF:InvokeServer("requestEntrance", requestedEntrance)
            end)

            if not okEntrance then
                transit.attempts = (transit.attempts or 0) + 1
                transit.phase = "retry-" .. direction
                transit.nextAttemptAt = tick() + math.min(6, 1.5 + transit.attempts * 1.25)
                Q.qlog("Cursed Ship: requestEntrance lỗi", tostring(entranceErr))
                return true
            end

            -- Chờ server cập nhật vị trí trước khi đánh giá cổng đã hoạt động chưa.
            local reachedExpectedSide = false
            for _ = 1, 10 do
                task.wait(0.15)
                local liveChar = LocalPlayer.Character
                local liveRoot = liveChar and liveChar:FindFirstChild("HumanoidRootPart")
                if liveRoot and Q.isCursedShipPosition(liveRoot.Position) == targetInShip then
                    hrp = liveRoot
                    reachedExpectedSide = true
                    break
                end
            end

            if reachedExpectedSide then
                transit.phase = targetInShip and "inside" or "outside"
                transit.direction = nil
                transit.attempts = 0
                transit.nextAttemptAt = tick() + 0.75
                if not targetInShip then
                    local liveRoot = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
                    if liveRoot and (liveRoot.Position - graveyardExitAnchor).Magnitude <= 220 then
                        Q.qlog("Cursed Ship: đã thoát gần điểm Graveyard được cấu hình", graveyardExitAnchor)
                    else
                        Q.qlog("Cursed Ship: đã chuyển ra ngoài, tiếp tục tới mục tiêu farm")
                    end
                else
                    Q.qlog("Cursed Ship: đã vào khu vực thuyền, tiếp tục Auto Farm/Quest")
                end
            else
                transit.attempts = (transit.attempts or 0) + 1
                transit.phase = "retry-" .. direction
                transit.nextAttemptAt = tick() + math.min(6, 1.5 + transit.attempts * 1.25)
                Q.qlog("Cursed Ship: chưa xác nhận được vị trí sau khi qua cổng; sẽ thử lại")
            end
            -- Dừng vòng hiện tại để các loop không bay đồng thời trong lúc đổi khu vực.
            return true
        end
    end

    -- =========================================================
    -- SEA 3: SUBMERGED ISLAND
    -- Level 2600+ phải nói chuyện với Submarine Worker ở Tiki Outpost,
    -- sau đó gọi đúng RemoteFunction RF/SubmarineWorkerSpeak.
    -- Chỉ trả về false khi đã xác nhận nhân vật thật sự ở dưới nước.
    -- =========================================================
    if World3 and pos.Y < -1000 then
        local function getRoot()
            local char = LocalPlayer.Character
            return char and char:FindFirstChild("HumanoidRootPart")
        end

        local function isInsideSubmerged()
            local root = getRoot()
            if not root then return false end
            local p = root.Position
            local questCenter = Vector3.new(10480, -2050, 9800)
            local dx, dz = p.X - questCenter.X, p.Z - questCenter.Z
            return p.Y < SUBMERGED_Y and (dx * dx + dz * dz) <= (4300 * 4300)
        end

        local function confirmedEntry()
            submergedTravelBusy = false
            submergedTravelAttempts = 0
            if Q.SUB and Q.SUB.set then Q.SUB.set("Đã xuống đảo dưới nước") end
            Q.qlog("Submerged: xác nhận đã xuống đảo dưới nước")
            return false
        end

        local function accessDenied()
            local txt = string.lower(Q.submergedDialogText())
            return string.find(txt, "occupied", 1, true) ~= nil
                or string.find(txt, "so many bandits", 1, true) ~= nil
        end

        local function waitForEntry(seconds)
            local deadline = tick() + seconds
            while tick() < deadline do
                task.wait(0.2)
                if isInsideSubmerged() then return true end
            end
            return isInsideSubmerged()
        end

        if isInsideSubmerged() then return confirmedEntry() end

        -- Không cho Auto Level bay tới vị trí quái dưới nước khi đang xử lý chuyến đi.
        if submergedTravelBusy then
            if tick() - submergedTravelLast < 10 then return true end
            submergedTravelBusy = false
        end
        if tick() - submergedTravelLast < 1.25 then return true end

        submergedTravelLast = tick()
        submergedTravelAttempts = submergedTravelAttempts + 1
        submergedTravelBusy = true

        -- Tìm NPC thật trước; chỉ dùng tọa độ dự phòng khi NPC chưa load.
        local worker = Q.submergedFindWorker()
        local workerPos = SUBMERGED_WORKER_POS
        if worker then
            pcall(function()
                workerPos = worker:IsA("BasePart") and worker.Position or worker:GetPivot().Position
            end)
        end

        Q.qlog("Submerged: tới Submarine Worker, lần " .. tostring(submergedTravelAttempts))
        local root = getRoot()
        if not root then
            submergedTravelBusy = false
            return true
        end

        -- DI CHUYỂN THEO 2 CHẶNG: bay lên cao trước, sau đó áp sát Submarine Worker.
        -- Dùng autoFarmEnabled (biến nội bộ menu), không chỉ dựa vào _G.AutoFarm,
        -- vì script Minh Hub không dùng _G.AutoFarm làm trạng thái chính.
        local function canContinueSubmergedTravel()
            return (autoFarmEnabled or (Q.SUB and Q.SUB.force) or (Q.DK and Q.DK.on) or _G.AutoFarm == true)
                and LocalPlayer.Character ~= nil
        end

        root = getRoot()
        if not root then
            submergedTravelBusy = false
            return true
        end

        local aboveWorker = CFrame.new(workerPos + Vector3.new(0, 60, 0))
        if (root.Position - aboveWorker.Position).Magnitude > 12 then
            local okFly, flyErr = pcall(function()
                flyTo(aboveWorker, 300, canContinueSubmergedTravel)
            end)
            if not okFly then Q.qlog("Submerged: lỗi bay tới phía trên NPC: " .. tostring(flyErr)) end
            task.wait(0.15)
        end

        if not canContinueSubmergedTravel() then
            submergedTravelBusy = false
            Q.qlog("Submerged: đã dừng di chuyển vì Auto Farm đã tắt")
            return true
        end

        root = getRoot()
        if not root then
            submergedTravelBusy = false
            return true
        end

        local nearWorker = CFrame.new(workerPos + Vector3.new(0, 3, 0))
        if (root.Position - nearWorker.Position).Magnitude > 10 then
            local okFly, flyErr = pcall(function()
                flyTo(nearWorker, 300, canContinueSubmergedTravel)
            end)
            if not okFly then Q.qlog("Submerged: lỗi bay áp sát NPC: " .. tostring(flyErr)) end
            task.wait(0.15)
        end

        root = getRoot()
        if not root then
            submergedTravelBusy = false
            return true
        end
        Q.qlog("Submerged: đã tới vị trí Submarine Worker")

        -- ƯU TIÊN RemoteFunction đúng theo đường dẫn trong bản Auto Travel:
        -- ReplicatedStorage.Modules.Net["RF/SubmarineWorkerSpeak"]
        -- Giữ thêm đường dẫn dự phòng cho các phiên bản game khác nhau.
        local function findSubmergedRemote()
            local modules = ReplicatedStorage:FindFirstChild("Modules")
            local net = modules and modules:FindFirstChild("Net")
            local rf = net and net:FindFirstChild("RF/SubmarineWorkerSpeak")
            if not rf and net then
                local nestedRF = net:FindFirstChild("RF")
                rf = nestedRF and nestedRF:FindFirstChild("SubmarineWorkerSpeak")
            end
            local rfFolder = ReplicatedStorage:FindFirstChild("RF")
            rf = rf or (rfFolder and rfFolder:FindFirstChild("SubmarineWorkerSpeak"))
            rf = rf or ReplicatedStorage:FindFirstChild("SubmarineWorkerSpeak")
            if rf and rf:IsA("RemoteFunction") then return rf end
            return nil
        end

        local remote = findSubmergedRemote()
        if remote then
            Q.qlog("Submerged: đang gọi RF/SubmarineWorkerSpeak")
            local callFinished, callOk, remoteResult = false, false, nil
            _G.MHSpawn(function()
                callOk, remoteResult = pcall(function()
                    return remote:InvokeServer("TravelToSubmergedIsland")
                end)
                callFinished = true
            end)

            local callDeadline = tick() + 5
            while not callFinished and tick() < callDeadline do task.wait(0.1) end
            if callFinished and callOk then
                Q.qlog("Submerged: remote đã phản hồi", tostring(remoteResult))
            elseif not callFinished then
                Q.qlog("Submerged: remote chưa phản hồi trong 5 giây; sẽ kiểm tra vị trí rồi thử hội thoại")
            else
                Q.qlog("Submerged: remote lỗi: " .. tostring(remoteResult))
            end

            -- Không xem remote trả về là thành công; chỉ xác nhận bằng tọa độ nhân vật.
            if waitForEntry(20) then return confirmedEntry() end
        else
            Q.qlog("Submerged: không tìm thấy RemoteFunction ở Modules.Net/RF; chuyển sang hội thoại NPC")
        end

        if accessDenied() then
            Q.qlog("Submerged: NPC từ chối chuyến đi; có thể chưa mở khóa hoặc chưa đủ điều kiện")
            if Q.SUB and Q.SUB.set then Q.SUB.set("NPC từ chối: kiểm tra điều kiện mở khóa đảo") end
            submergedTravelBusy = false
            submergedTravelLast = tick() + 20
            return true
        end

        -- DỰ PHÒNG: mở hội thoại và tự chọn Yes. Bấm được Yes vẫn chưa đủ;
        -- phải chờ xác nhận nhân vật thật sự ở dưới biển.
        worker = Q.submergedFindWorker() or worker
        if worker then
            Q.qlog("Submerged: đang thử hội thoại NPC làm phương án dự phòng")
            Q.submergedViaDialog(worker)
        else
            Q.qlog("Submerged: không thấy NPC để mở hội thoại dự phòng")
        end

        if isInsideSubmerged() or waitForEntry(10) then return confirmedEntry() end
        if accessDenied() then
            Q.qlog("Submerged: NPC từ chối chuyến đi; kiểm tra điều kiện mở khóa")
            if Q.SUB and Q.SUB.set then Q.SUB.set("NPC từ chối: kiểm tra điều kiện mở khóa đảo") end
            submergedTravelLast = tick() + 20
        else
            Q.qlog("Submerged: chưa xác nhận được vị trí dưới nước; sẽ thử lại")
            if Q.SUB and Q.SUB.set then Q.SUB.set("Chưa xuống được, đang thử lại...") end
            submergedTravelLast = tick() + 2
        end
        submergedTravelBusy = false
        return true
    end

    -- Sea 1 / Sea 2
    local commF = getCommF()
    if not commF then return false end

    -- SEA 1: xử lý entrance tới Skylands ở level 450-524 trước khi
    -- Auto Quest cố bay xa đến NPC. Dùng remote entrance theo từng khoảng level,
    -- giống logic trong snippet người dùng gửi; có cooldown để không spam remote.
    local levelNow = getLevel()
    -- Đang ở Underwater City (X > 50000) mà đích nằm ngoài (Skylands...): PHẢI thoát thành phố trước.
    -- Lỗi cũ: nhánh Skylands bên dưới gọi requestEntrance ngay trong thành phố (không có tác dụng) rồi return true mãi -> kẹt dưới nước.
    if World1 and hrp.Position.X > 50000 and pos.X < 50000 then
        Q.leaveUnderwaterCity(hrp)
        return true
    end
    if World1 and autoFarmEnabled and pos.Y > 800
        and levelNow >= 450 and levelNow <= 524
        and ((hrp.Position - pos).Magnitude > 10000
            or ((hrp.Position - pos).Magnitude > 1500 and hrp.Position.Y < pos.Y - 300)) then
        if tick() < (Q.skyEntranceWaitUntil or 0) then
            return true
        end

        local skyEntrance
        if levelNow <= 474 then
            skyEntrance = Vector3.new(-4607.82275, 872.54248, -1667.55688)
        else
            skyEntrance = Vector3.new(-7894.61768, 5547.14160, -380.29120)
        end

        -- LỖI TRONG VIDEO: thoát Underwater City ra bãi cát gần Whirlpool rồi đứng yên vì requestEntrance bị gọi từ
        -- rất xa điểm vào Skylands (server không dịch chuyển). Giống cổng Fishman: phải BAY TỚI điểm vào trước,
        -- tới sát rồi mới gọi requestEntrance.
        local function skyRoot()
            local c = LocalPlayer.Character
            return c and c:FindFirstChild("HumanoidRootPart")
        end
        if (hrp.Position - skyEntrance).Magnitude > 60 then
            Q.qlog("Sea 1 Skylands: bay tới điểm vào Skylands cho level " .. tostring(levelNow), skyEntrance)
            flyTo(CFrame.new(skyEntrance), 190, function()
                return autoFarmEnabled and World1
            end)
            if not autoFarmEnabled then return true end
        end
        local r2 = skyRoot()
        if not r2 then return true end
        if (r2.Position - skyEntrance).Magnitude > 120 then return true end   -- chưa tới (bị ngắt) -> thử lại vòng sau
        r2.AssemblyLinearVelocity = Vector3.zero
        r2.AssemblyAngularVelocity = Vector3.zero
        Q.skyEntranceWaitUntil = tick() + 4
        Q.qlog("Sea 1 Skylands: requestEntrance cho level " .. tostring(levelNow), skyEntrance)
        local okEntrance, entranceErr = pcall(function()
            commF:InvokeServer("requestEntrance", skyEntrance)
        end)
        if not okEntrance then
            Q.qlog("Sea 1 Skylands: requestEntrance lỗi", tostring(entranceErr))
            Q.skyEntranceWaitUntil = tick() + 2
        end
        task.wait(0.6)
        return true
    end

    local entrance
    if World1 and pos.X > 50000 and hrp.Position.X < 50000 then
        if tick() < (Q.entranceWaitUntil or 0) then return true end   -- vừa gọi vào, đợi game dịch chuyển xuống
        if Q.flyToFishmanGate(hrp) then return true end   -- bay tới cổng vào + đứng chờ
        entrance = Vector3.new(61163.8515625, 5.342342376708252, 1819.7841796875)
    elseif World2 and pos.Z > 30000 and hrp.Position.Z < 30000 then
        -- Fallback for callers whose target is beyond the standard Sea 2 ship region.
        entrance = Vector3.new(923.21252441406, 126.9760055542, 32852.83203125)
    end
    -- Đang ở Underwater City mà mục tiêu kế tiếp nằm bên ngoài (farm level xong ở đây) -> bay tới điểm thoát
    if not entrance and World1 and pos.X < 50000 and hrp.Position.X > 50000 then
        Q.leaveUnderwaterCity(hrp)
        return true   -- chưa ra khỏi thành phố thì chờ lượt sau; không để người gọi tween ~57000 studs qua hư không
    end
    if not entrance then return false end
    if tick() - (Q.lastEntrance or 0) < 6 then return false end
    Q.lastEntrance = tick()
    Q.qlog("requestEntrance ->", entrance)
    pcall(function() commF:InvokeServer("requestEntrance", entrance) end)
    if World1 then Q.entranceWaitUntil = tick() + Q.PORTAL_WAIT + 2 end   -- đợi xuống đảo dưới nước
    Q.gateArriveAt = nil   -- lần sau quay lại cổng sẽ đứng chờ lại từ đầu
    task.wait(1)
    return true
end

LocalPlayer.CharacterAdded:Connect(function()
    Q.lastCharSpawn = tick()
end)

function Q.isGuiShown(obj)
    local pg = LocalPlayer.PlayerGui
    local cur = obj
    while cur and cur ~= pg do
        if cur:IsA("GuiObject") and not cur.Visible then return false end
        if cur:IsA("ScreenGui") and not cur.Enabled then return false end
        cur = cur.Parent
    end
    return true
end

-- (1) kiểu cũ
function Q.classicQuestVisible()
    local mainGui = LocalPlayer.PlayerGui:FindFirstChild("Main")
    local q = mainGui and mainGui:FindFirstChild("Quest")
    return (q and q.Visible) == true
end

function Q.findProgressIn(root)
    for _, d in ipairs(root:GetDescendants()) do
        if d:IsA("TextLabel") and d.Text ~= "" then
            local c, t = string.match(d.Text, "^%s*%(?(%d+)%s*/%s*(%d+)%)?%s*$")
            if not c then c, t = string.match(d.Text, "(%d+)%s*/%s*(%d+)") end
            if c and t then return tonumber(c), tonumber(t) end
        end
    end
    return nil, nil
end

-- (2) quét tổng quát: nhãn đang hiện chứa "defeat" và tên quái (vd "Defeat 8 Living Zombies")
function Q.genericQuestScan(mobName)
    local lm = string.lower(mobName)
    for _, d in ipairs(LocalPlayer.PlayerGui:GetDescendants()) do
        if d:IsA("TextLabel") and d.Text ~= "" then
            local t = string.lower(d.Text)
            if string.find(t, "defeat", 1, true) and string.find(t, lm, 1, true) and Q.isGuiShown(d) then
                -- tìm tiến độ x/y gần đó (lên tối đa 3 cấp cha)
                local c, tot
                local p = d.Parent
                for _ = 1, 3 do
                    if not p or p == LocalPlayer.PlayerGui then break end
                    c, tot = Q.findProgressIn(p)
                    if c then break end
                    p = p.Parent
                end
                return true, c, tot
            end
        end
    end
    return false
end

-- HasQuest: đang có quest hay không (kết hợp lớp 1 + lớp 2)
local function HasQuest()
    if Q.classicQuestVisible() then return true end
    return tick() - Q.genericSeenAt < 1.6
end

-- (3) đếm quái đã giết (chỉ đếm quái đúng tên quest, gần người chơi)
function Q.hookMob(mob)
    if Q.hookedMobs[mob] then return end
    local hum = mob:FindFirstChildOfClass("Humanoid")
    if not hum then return end
    Q.hookedMobs[mob] = true
    hum.Died:Connect(function()
        if Q.currentQuestMobName and string.find(string.lower(mob.Name), string.lower(Q.currentQuestMobName), 1, true) then
            local myHrp = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
            local mobHrp = mob:FindFirstChild("HumanoidRootPart")
            if myHrp and mobHrp and (myHrp.Position - mobHrp.Position).Magnitude < 250 then
                Q.killsSinceAccept += 1
            end
        end
    end)
end

_G.MHSpawn(function()
    local enemies = workspace:WaitForChild("Enemies", 30)
    if not enemies then return end
    for _, m in ipairs(enemies:GetChildren()) do Q.hookMob(m) end
    enemies.ChildAdded:Connect(function(m)
        task.wait(0.2)
        Q.hookMob(m)
    end)
end)

function Q.dumpQuestGui()
    local n = 0
    pcall(function()
        for _, d in ipairs(LocalPlayer.PlayerGui:GetDescendants()) do
            if d:IsA("TextLabel") and d.Text ~= "" and Q.isGuiShown(d) and n < 30 then
                n += 1
                Q.qlog("GUI:", d:GetFullName(), "=", d.Text)
            end
        end
    end)
end

-- Luồng nền: cập nhật trạng thái quest + tiến độ
_G.MHSpawn(function()
    local lastGeneric = 0
    while true do
        task.wait(0.2)
        if Q.classicQuestVisible() then
            Q.guiDetectionWorks = true
            Q.lastQuestSeen = tick()
            local mainGui = LocalPlayer.PlayerGui:FindFirstChild("Main")
            local q = mainGui and mainGui:FindFirstChild("Quest")
            if q then
                local c, t = Q.findProgressIn(q)
                if c then
                    if c ~= Q.lastCur or t ~= Q.lastTotal then Q.qlog("Tiến độ:", c .. "/" .. t) end
                    Q.lastCur, Q.lastTotal = c, t
                end
            end
        elseif Q.currentQuestMobName and tick() - lastGeneric >= 1 then
            lastGeneric = tick()
            local ok, found, c, t = pcall(Q.genericQuestScan, Q.currentQuestMobName)
            if ok and found then
                Q.genericSeenAt = tick()
                Q.guiDetectionWorks = true
                Q.lastQuestSeen = tick()
                if c then
                    if c ~= Q.lastCur or t ~= Q.lastTotal then Q.qlog("Tiến độ:", c .. "/" .. t) end
                    Q.lastCur, Q.lastTotal = c, t
                end
            end
        end
    end
end)

-- Trả về TRUE khi đang có quest (hoặc cho phép đi farm luôn),
-- FALSE khi đang trong quá trình nhận quest.
-- QUY TẮC: còn quest thì tuyệt đối không nhận lại / không huỷ -> làm xong mới nhận quest tiếp theo.
-- TỰ DÒ NPC NHẬN QUEST (đề phòng game đổi vị trí đảo/NPC như bản làm lại Sea 1):
--   0) Vị trí đã từng nhận quest thành công trong phiên này (Q.npcLearned) -> dùng trước.
--   1) NPC có Humanoid trong workspace.NPCs nằm sát toạ độ ghi sẵn -> lấy vị trí THẬT của NPC đó.
--   2) Toạ độ ghi sẵn đã lệch: xét NPC gần điểm hồi sinh quái nhất (cùng đảo), xoay vòng theo
--      số lần nhận quest thất bại để lần lượt thử từng NPC.
Q.npcLearned = Q.npcLearned or {}
Q.npcListAt, Q.npcList = 0, {}
Q.lastResolvedQuestNpc = nil

-- Khóa riêng cho từng nhiệm vụ: tránh dùng nhầm vị trí NPC của một quest khác
-- dù hai quest dùng chung QuestName nhưng khác level/mob.
function Q.makeQuestIdentity(questName, questLevel, mobName)
    return table.concat({
        string.lower(tostring(questName or "")),
        tostring(questLevel or ""),
        Q.normMob(mobName or "")
    }, ":")
end

local function compactNpcName(value)
    local n = string.lower(tostring(value or ""))
    n = string.gsub(n, "%s*%[.-%]%s*$", "")
    n = string.gsub(n, "[^%w]", "")
    -- Chuẩn hóa các kiểu tên thường gặp: CakeQuest1Giver, HauntedQuestGiver1...
    n = string.gsub(n, "questgiver%d*$", "")
    n = string.gsub(n, "giver%d*$", "")
    n = string.gsub(n, "quest%d+$", "quest")
    return n
end

local function isQuestNpcName(value)
    local n = string.lower(tostring(value or ""))
    return string.find(n, "quest", 1, true) ~= nil
        or string.find(n, "giver", 1, true) ~= nil
        or string.find(n, "adventurer", 1, true) ~= nil
end

function Q.questNpcCandidates(forceRefresh)
    if not forceRefresh and tick() - Q.npcListAt < 20 and #Q.npcList > 0 then
        return Q.npcList
    end

    Q.npcListAt = tick()
    local list = {}
    local folder = workspace:FindFirstChild("NPCs")
    if folder then
        for _, m in ipairs(folder:GetDescendants()) do
            if m:IsA("Model") and m:FindFirstChildOfClass("Humanoid")
                and not Players:GetPlayerFromCharacter(m) then
                local ok, cf = pcall(function() return m:GetPivot() end)
                if ok and cf then
                    list[#list + 1] = {
                        model = m,
                        name = m.Name,
                        pos = cf.Position,
                        questLike = isQuestNpcName(m.Name),
                        compact = compactNpcName(m.Name),
                    }
                end
            end
        end
    end
    Q.npcList = list
    return list
end

function Q.ResolveQuestNpc(questName, hardPos, mobName, questLevel)
    if not hardPos then return nil end

    local identity = Q.makeQuestIdentity(questName, questLevel, mobName)
    local function usePosition(pos, sourceName, saveImmediately)
        if not pos then return hardPos end
        Q.lastResolvedQuestNpc = { key = identity, pos = pos, name = sourceName }
        if saveImmediately then Q.npcLearned[identity] = pos end
        return pos
    end

    -- 1) Vị trí từng nhận quest thành công cho đúng quest + level + mob.
    local learned = Q.npcLearned[identity]
    if learned and (learned - hardPos).Magnitude <= 2500 then
        Q.qlog("NPC quest: dùng vị trí đã xác nhận", tostring(questName), tostring(mobName))
        return usePosition(learned, "learned", false)
    end

    local list = Q.questNpcCandidates()
    if #list == 0 then
        Q.qlog("NPC quest: chưa tải được workspace.NPCs; dùng tọa độ quest đã cấu hình", tostring(questName))
        return usePosition(hardPos, "quest-data", false)
    end

    -- 2) Vị trí cấu hình trùng với NPC thật: đây là tín hiệu mạnh nhất.
    local direct, directDistance = nil, 85
    for _, c in ipairs(list) do
        local d = (c.pos - hardPos).Magnitude
        if d < directDistance then
            direct, directDistance = c, d
        end
    end
    if direct then
        Q.qlog("NPC quest: khớp tọa độ", direct.name, "|", tostring(questName), "| cách", math.floor(directDistance))
        return usePosition(direct.pos, direct.name, false)
    end

    -- 3) Tọa độ NPC đã thay đổi: so khớp tên QuestName với tên model NPC trước,
    -- rồi mới dùng khoảng cách để phân xử. Không xoay vòng qua NPC ngẫu nhiên.
    local expected = compactNpcName(questName)
    local named, namedScore = nil, -math.huge
    for _, c in ipairs(list) do
        local d = (c.pos - hardPos).Magnitude
        if d <= 2500 and expected ~= "" and c.compact ~= "" then
            local affinity = 0
            if c.compact == expected then
                affinity = 1200
            elseif string.find(c.compact, expected, 1, true)
                or (#c.compact >= 5 and string.find(expected, c.compact, 1, true)) then
                affinity = 850
            else
                local stem = string.gsub(expected, "quest$", "")
                if #stem >= 4 and string.find(c.compact, stem, 1, true) then
                    affinity = 520
                end
            end

            if affinity > 0 then
                local score = affinity - d * 0.22
                if score > namedScore then
                    named, namedScore = c, score
                end
            end
        end
    end
    if named and namedScore >= 250 then
        Q.qlog("NPC quest: khớp tên NPC", named.name, "|", tostring(questName), "| điểm", math.floor(namedScore))
        return usePosition(named.pos, named.name, false)
    end

    -- 4) Dự phòng cho NPC có tên chung như "Quest Giver": chỉ xét NPC có dấu hiệu
    -- nhận nhiệm vụ và nằm gần khu vực quest/spawn; loại merchant/trainer để tránh chọn nhầm.
    local anchor = nil
    if mobName then
        local okSpawn, spawnPos = pcall(GetQuestMobSpawn, mobName, hardPos)
        if okSpawn then anchor = spawnPos end
    end
    anchor = anchor or hardPos

    local generic, genericScore = nil, -math.huge
    for _, c in ipairs(list) do
        local raw = string.lower(tostring(c.name))
        local merchantLike = string.find(raw, "dealer", 1, true)
            or string.find(raw, "teacher", 1, true)
            or string.find(raw, "shop", 1, true)
            or string.find(raw, "trainer", 1, true)
        if c.questLike and not merchantLike then
            local dHard = (c.pos - hardPos).Magnitude
            local dAnchor = (c.pos - anchor).Magnitude
            if dHard <= 1400 and dAnchor <= 1600 then
                local score = 300 - dHard * 0.16 - dAnchor * 0.05
                if score > genericScore then
                    generic, genericScore = c, score
                end
            end
        end
    end
    if generic and genericScore > 0 then
        Q.qlog("NPC quest: dự phòng theo khu vực", generic.name, "|", tostring(questName))
        return usePosition(generic.pos, generic.name, false)
    end

    -- Không tìm được ứng viên đủ tin cậy thì dùng vị trí dữ liệu gốc; tuyệt đối không
    -- chọn NPC bất kỳ chỉ vì gần điểm spawn, tránh bay đến NPC shop/đào tạo.
    Q.qlog("NPC quest: không có ứng viên đáng tin; giữ tọa độ dự phòng", tostring(questName), tostring(mobName))
    return usePosition(hardPos, "quest-data", false)
end

-- Đọc quái mà quest ĐANG HIỆN trên GUI đang nhắm tới. Trả về: true = đúng quái, false = quest khác quái cần farm, nil = không đọc được.
function Q.activeQuestMatches(mobName)
    if not mobName then return nil end
    local mainGui = LocalPlayer.PlayerGui:FindFirstChild("Main")
    local q = mainGui and mainGui:FindFirstChild("Quest")
    if not q or not q.Visible then return nil end
    local want = Q.normMob(mobName)
    local sawDefeat = false
    for _, d in ipairs(q:GetDescendants()) do
        if d:IsA("TextLabel") and d.Text ~= "" and Q.isGuiShown(d) then
            local t = string.lower(d.Text)
            t = string.gsub(t, "possessed", "posessed")
            if string.find(t, "defeat", 1, true) then
                sawDefeat = true
                -- chấp nhận số ít/nhiều ("Zombies") bằng cách so khớp tên bỏ chữ 's' cuối
                local stem = string.gsub(want, "s$", "")
                if string.find(t, want, 1, true) or string.find(t, stem, 1, true) then return true end
            end
        end
    end
    if sawDefeat then return false end
    return nil
end

-- Bay tới NPC quest và đứng SÁT NPC (<= 22 studs). Thử lại tối đa 3 lần, lần cuối dịch thẳng khi đã ở gần.
-- Trả về true nếu đã tới nơi; false nếu bị hủy (tắt Auto Farm) hoặc không tới được.
function Q.approachQuestNpc(npcPos)
    local function myHrp()
        local c = LocalPlayer.Character
        return c and c:FindFirstChild("HumanoidRootPart")
    end
    for attempt = 1, 3 do
        local hrp = myHrp()
        if not hrp then return false end
        if (hrp.Position - npcPos).Magnitude <= 22 then return true end
        flyTo(CFrame.new(npcPos + Vector3.new(0, 3, 0)), nil, function() return autoFarmEnabled end)
        if not autoFarmEnabled then stopAllFlying() return false end
        hrp = myHrp()
        if not hrp then return false end
        if (hrp.Position - npcPos).Magnitude <= 22 then return true end
        if attempt == 3 and (hrp.Position - npcPos).Magnitude <= 150 then
            pcall(function() hrp.CFrame = CFrame.new(npcPos + Vector3.new(0, 3, 0)) end)
            task.wait(0.15)
            return true
        end
        task.wait(0.2)
    end
    local hrp = myHrp()
    return hrp ~= nil and (hrp.Position - npcPos).Magnitude <= 40
end

local function claimQuestCore(questName, questLevel, mobName, questNpcPos)
    if not questName then return true end
    local key = Q.makeQuestIdentity(questName, questLevel, mobName)
    questNpcPos = Q.ResolveQuestNpc(questName, questNpcPos, mobName, questLevel)
    Q.currentQuestMobName = mobName

    -- 1) Đang có quest -> cứ đánh tiếp. NHƯNG nếu quest đang hiện là của quái KHÁC quái cần farm
    -- (quest cũ còn sót / đổi level) thì hủy để nhận đúng quest của quái hiện tại.
    if HasQuest() then
        local match = Q.activeQuestMatches(mobName)
        -- KHÔNG hủy quest Elite Hunter (và các luồng quest riêng) - trước đây gây vòng lặp Abandon/nhận lại.
        local otherQuest = _G.EliteHunter == true or _G.EliteBusy == true
        if not otherQuest then
            local okE, eq = pcall(function() return EH.questState() end)
            otherQuest = okE and eq == true
        end
        -- Mỗi quest chỉ hủy tối đa 2 lần để chắc chắn không lặp vô hạn.
        Q.abandonCount = Q.abandonCount or {}
        if otherQuest or (Q.abandonCount[key] or 0) >= 2 then match = true end
        if match == false and tick() - Q.questAcceptedAt > 8 then
            Q.mismatchCount = (Q.mismatchCount or 0) + 1
            if Q.mismatchCount >= 3 and tick() - (Q.lastAbandonAt or 0) > 15 then
                Q.mismatchCount = 0
                Q.lastAbandonAt = tick()
                Q.abandonCount[key] = (Q.abandonCount[key] or 0) + 1
                Q.qlog("Quest đang hiện KHÔNG phải của", tostring(mobName), "-> hủy quest cũ để nhận đúng quest")
                local cf0 = getCommF()
                if cf0 then pcall(function() cf0:InvokeServer("AbandonQuest") end) end
                Q.lastQuestSeen = 0
                Q.acceptedQuestKey = nil
                Q.lastQuestAttempt = 0
                task.wait(0.6)
                return false
            end
        else
            Q.mismatchCount = 0
        end
        Q.lastQuestSeen = tick()
        if Q.acceptedQuestKey == nil then Q.acceptedQuestKey = key end
        Q.questAttempts = 0
        return true
    end

    -- 2) Vừa hồi sinh: chờ GUI load lại rồi mới kết luận
    if tick() - Q.lastCharSpawn < Q.QUEST_RESPAWN_WAIT then return false end

    -- 3a) Chế độ dự phòng (không đọc được GUI quest): dựa vào số quái đã giết từ lúc nhận quest
    if not Q.guiDetectionWorks and Q.questAcceptedAt > 0 then
        local need = Q.lastTotal or Q.QUEST_DEFAULT_KILLS
        if Q.killsSinceAccept < need and tick() - Q.questAcceptedAt < Q.QUEST_MAX_TIME then
            return true
        end
        Q.qlog("Chế độ dự phòng: đã giết", Q.killsSinceAccept .. "/" .. need, "-> nhận quest mới")
    end

    -- 3b) GUI quest vừa tắt: phân biệt "quest đã xong" và "GUI lỗi"
    if Q.guiDetectionWorks and Q.lastQuestSeen > 0 then
        local finished = (Q.lastCur == nil) or (Q.lastTotal == nil) or (Q.lastCur >= Q.lastTotal - 1)
        local waitNeeded = finished and Q.QUEST_HIDE_GRACE or Q.QUEST_LOST_WAIT
        if tick() - Q.lastQuestSeen < waitNeeded then
            return true
        end
    end

    if tick() < Q.questGiveUpUntil then return true end
    if tick() - Q.lastQuestAttempt < Q.QUEST_RETRY_DELAY then return false end

    local character = LocalPlayer.Character
    local hrp = character and character:FindFirstChild("HumanoidRootPart")
    if not hrp then return false end

    -- Sea 3 Submerged phải xử lý bước NPC trước; không phụ thuộc CommF_
    -- vì Auto Level cần vào đảo trước khi nhận quest ở dưới nước.
    if Q.enterIfNeeded(hrp, questNpcPos, "quest") then return false end

    local commF = getCommF()
    if not commF then return true end

    if (hrp.Position - questNpcPos).Magnitude > 22 then
        Q.qlog("Cần nhận quest mới -> bay tới NPC:", questName, questLevel)
        -- Bay tới NPC quest có điều kiện dừng: tắt Auto Farm giữa chừng thì hủy ngay.
        local arrived = Q.approachQuestNpc(questNpcPos)
        if not autoFarmEnabled then stopAllFlying() return false end
        hrp = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
        if not hrp then return false end
        if HasQuest() then Q.lastQuestSeen = tick(); return true end
        if not arrived then
            Q.qlog("Chưa tới sát NPC, thử lại:", math.floor((hrp.Position - questNpcPos).Magnitude), "studs")
            return false
        end
        task.wait(0.25)   -- đứng yên 1 chút cho server cập nhật vị trí rồi mới gọi StartQuest
    end

    Q.lastQuestAttempt = tick()
    Q.questAttempts += 1
    Q.qlog("StartQuest", questName, questLevel, "(lần " .. Q.questAttempts .. ")")
    local okCall = pcall(function() commF:InvokeServer("StartQuest", questName, questLevel) end)

    -- Chờ GUI quest hiện ra (tối đa 4s)
    local t0 = tick()
    while tick() - t0 < 4 and not HasQuest() do
        -- kiểm tra thêm bằng quét tổng quát cho giao diện mới
        local ok, found = pcall(Q.genericQuestScan, mobName)
        if ok and found then Q.genericSeenAt = tick(); Q.guiDetectionWorks = true end
        task.wait(0.15)
    end

    if HasQuest() then
        Q.questAttempts = 0
        Q.acceptedQuestKey = key
        Q.questAcceptedAt = tick()
        Q.killsSinceAccept = 0
        Q.lastQuestSeen = tick()
        Q.lastCur, Q.lastTotal = nil, nil
        cancelFarmTween()
        targetEnemy = nil
        Q.qlog("Đã nhận quest (thấy GUI), đi farm")
        -- Nhớ vị trí nhận quest thành công để lần sau bay thẳng tới đó (kể cả khi toạ độ ghi sẵn đã lệch)
        pcall(function()
            local resolved = Q.lastResolvedQuestNpc
            if resolved and resolved.key == key and resolved.pos then
                Q.npcLearned[key] = resolved.pos
            end
        end)
        return true
    end

    if okCall and not Q.guiDetectionWorks then
        -- Gọi remote không lỗi nhưng không đọc được GUI -> coi như đã nhận, dùng chế độ đếm quái
        Q.questAttempts = 0
        Q.acceptedQuestKey = key
        Q.questAcceptedAt = tick()
        Q.killsSinceAccept = 0
        Q.lastCur, Q.lastTotal = nil, nil
        cancelFarmTween()
        targetEnemy = nil
        Q.qlog("KHÔNG đọc được GUI quest -> dùng chế độ đếm quái. Gửi dòng GUI bên dưới cho dev:")
        Q.dumpQuestGui()
        return true
    end

    if Q.questAttempts >= 3 then
        Q.questAttempts = 0
        Q.questGiveUpUntil = tick() + 20
        Q.npcLearned[key] = nil          -- vị trí NPC đang dùng có thể sai -> dò lại ở lần sau
        Q.npcListAt = 0
        Q.qlog("Nhận quest thất bại 3 lần, bỏ qua 20s để farm")
        return true
    end
    return false
end

local function ClaimQuest()
    if not autoQuestEnabled then return true end
    local questName, questLevel, mobName, questNpcPos = GetQuestData()
    return claimQuestCore(questName, questLevel, mobName, questNpcPos)
end

-- HÀM TỰ ĐỘNG NHẬN QUEST TẠI ĐẢO XƯƠNG (SEA 3)
local function ClaimBonesQuest()
    if not autoQuestEnabled or not World3 then return true end
    local questName, questLevel, mobName, questNpcPos = GetHauntedQuestData()
    return claimQuestCore(questName, questLevel, mobName, questNpcPos)
end

-- NHIỆM VỤ ĐẢO BÁNH (CAKE LAND) DÙNG KHI FARM CAKE PRINCE
-- Quái Cookie Crafter / Cake Guard / Baking Staff / Head Baker đều được tính vào bộ đếm gọi Cake Prince.
function Q.GetCakeQuestData()
    local level = getLevel()
    if level < 2225 then
        return "CakeQuest1", 1, "Cookie Crafter", Vector3.new(-2021.32, 37.80, -12028.73), Vector3.new(-2374.14, 37.80, -12125.31)
    elseif level < 2250 then
        return "CakeQuest1", 2, "Cake Guard", Vector3.new(-2021.32, 37.80, -12028.73), Vector3.new(-1598.31, 43.77, -12244.58)
    elseif level < 2275 then
        return "CakeQuest2", 1, "Baking Staff", Vector3.new(-1927.92, 37.80, -12842.54), Vector3.new(-1887.80, 77.62, -12998.35)
    else
        return "CakeQuest2", 2, "Head Baker", Vector3.new(-1927.92, 37.80, -12842.54), Vector3.new(-2216.19, 82.88, -12869.29)
    end
end

function Q.ClaimCakeQuest()
    if not autoQuestEnabled or not World3 then return true end
    local questName, questLevel, mobName, questNpcPos = Q.GetCakeQuestData()
    return claimQuestCore(questName, questLevel, mobName, questNpcPos)
end

-- UI HELPERS & THEME CONFIG (BANANA CAT-INSPIRED MINH HUB STYLE)
-- Banana Cat-inspired palette: matte charcoal panels with warm banana-gold accents.
local BANANA_YELLOW       = Color3.fromRGB(239, 193, 66)
local BANANA_DARK         = Color3.fromRGB(105, 82, 35)
local BANANA_BG           = Color3.fromRGB(18, 18, 20)
local BANANA_SIDEBAR      = Color3.fromRGB(13, 13, 15)
local BANANA_CARD         = Color3.fromRGB(31, 31, 35)
local BANANA_CARD_BORDER  = Color3.fromRGB(58, 54, 45)
local BANANA_TEXT_ON      = Color3.fromRGB(255, 255, 255)

local function addCorner(parent, radius)
    local corner = Instance.new("UICorner")
    corner.CornerRadius = UDim.new(0, radius)
    corner.Parent = parent
    return corner
end

local function addStroke(parent, color, thickness)
    local stroke = Instance.new("UIStroke")
    stroke.Color = color
    stroke.Thickness = thickness
    stroke.Parent = parent
    return stroke
end

local function getTargetParent()
    local ok, hui = pcall(gethui)
    if ok and hui then return hui end
    local okCore, coreGui = pcall(function() return game:GetService("CoreGui") end)
    if okCore and coreGui then return coreGui end
    return LocalPlayer:WaitForChild("PlayerGui", 10) or LocalPlayer:WaitForChild("PlayerGui")
end

local uiContainer = getTargetParent()

pcall(function()
    for _, oldName in ipairs({"MinhHubBloxFruits", "BananaCatHub", "RedzHubBloxFruits"}) do
        if uiContainer:FindFirstChild(oldName) then
            uiContainer[oldName]:Destroy()
        end
    end
end)

-- TẠO UI GIAO DIỆN MENU
local screenGui = Instance.new("ScreenGui")
screenGui.Name = "MinhHubBloxFruits"
screenGui.ResetOnSpawn = false
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.DisplayOrder = 999999
screenGui.Enabled = false  -- ẩn menu cho tới khi dựng xong giao diện (bật ở cuối file)
_G.MinhHubUserHidden = false
_G.MinhHubMenuGui = screenGui

pcall(function()
    if syn and type(syn) == "table" and syn.protect_gui then
        syn.protect_gui(screenGui)
    end
end)
screenGui.Parent = uiContainer

local toggleBtn = Instance.new("ImageButton")
toggleBtn.Name = "MinhHubOpenButton"
toggleBtn.Size = UDim2.new(0, 58, 0, 58)
toggleBtn.Position = UDim2.new(0, 4, 1, -72)  -- nút tròn đen viền vàng, góc dưới trái (giống ảnh mẫu)
toggleBtn.BackgroundColor3 = Color3.fromRGB(12, 12, 12)
toggleBtn.Image = ""
toggleBtn.ImageColor3 = BANANA_YELLOW
toggleBtn.Parent = screenGui
addCorner(toggleBtn, 29)  -- hình tròn
addStroke(toggleBtn, BANANA_YELLOW, 3)
do
    local bananaIcon = Instance.new("TextLabel")
    bananaIcon.Size = UDim2.new(1, 0, 1, 0)
    bananaIcon.BackgroundTransparency = 1
    bananaIcon.Text = "M"
    bananaIcon.TextColor3 = BANANA_YELLOW
    bananaIcon.TextSize = 30
    bananaIcon.Font = Enum.Font.GothamBlack
    bananaIcon.Active = false
    bananaIcon.Parent = toggleBtn
end

-- Nút tròn kéo thả được (kéo > 6px thì di chuyển, không mở menu; chạm nhẹ thì mở/đóng)
do
    local UIS_ = game:GetService("UserInputService")
    local dragging, startPos, startInput, moved = false, nil, nil, false
    toggleBtn.InputBegan:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
            dragging, moved = true, false
            startInput = i.Position
            startPos = toggleBtn.Position
        end
    end)
    UIS_.InputChanged:Connect(function(i)
        if dragging and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then
            local d = i.Position - startInput
            if d.Magnitude > 6 then moved = true end
            if moved then
                local vp = workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize or Vector2.new(1280, 720)
                local x = math.clamp(startPos.X.Offset + d.X, 0, vp.X - toggleBtn.AbsoluteSize.X)
                local y = math.clamp(startPos.Y.Offset + (startPos.Y.Scale * vp.Y - startPos.Y.Scale * vp.Y) + d.Y, -vp.Y, vp.Y)
                toggleBtn.Position = UDim2.new(startPos.X.Scale, x, startPos.Y.Scale, y)
            end
        end
    end)
    UIS_.InputEnded:Connect(function(i)
        if dragging and (i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch) then
            dragging = false
            if moved then
                _G.MHBtnDragged = true
                task.delay(0.15, function() _G.MHBtnDragged = false end)
            end
        end
    end)
end

local MH = { W = 640, H = 370, HEAD = 30, SIDE = 190 }
-- [FIX MẤT HÌNH ICON] Font Gotham của Roblox không có nhiều ký tự symbol/emoji (♛ ☄ ✦ ▣ ⚙ ◉ ▤ ✕ ▢ ▼ ▲ ✓ □ 🔥 👑 ...)
-- nên chúng hiện thành ô trống hoặc mất hẳn. Bộ lọc này đổi các ký tự thay thế bằng ASCII,
-- bỏ emoji còn lại, và giữ nguyên chữ tiếng Việt. Áp dụng cho mọi TextLabel/TextButton trong menu,
-- kể cả khi nội dung đổi sau này.
MH.glyphMap = {
    ["✅"] = "(OK)", ["❌"] = "(X)", ["⚠"] = "(!)", ["⏳"] = "(...)",
    ["✓"] = "[x]", ["✔"] = "[x]", ["□"] = "[ ]", ["▢"] = "[]",
    ["✕"] = "X", ["✖"] = "X", ["▼"] = "v", ["▲"] = "^", ["▪"] = "-",
    ["→"] = "->", ["≥"] = ">=", ["█"] = "#", ["░"] = "-",
}
MH.glyphHooked = setmetatable({}, {__mode = "k"})

function MH.glyphFixText(s)
    if type(s) ~= "string" or not string.find(s, "[\226\227\240\239]") then return s end
    local ok, out = pcall(function()
        local parts, changed = {}, false
        for _, cp in utf8.codes(s) do
            local ch = utf8.char(cp)
            if (cp >= 0x2190 and cp <= 0x2BFF) or (cp >= 0x1F000 and cp <= 0x1FAFF)
                or cp == 0xFE0F or cp == 0x200D then
                changed = true
                parts[#parts + 1] = MH.glyphMap[ch] or ""
            else
                parts[#parts + 1] = ch
            end
        end
        if not changed then return s end
        local r = table.concat(parts)
        r = string.gsub(r, "%s+", " ")
        r = string.gsub(r, "^%s+", "")
        r = string.gsub(r, "%s+$", "")
        return r
    end)
    if ok and out then return out end
    return s
end

function MH.glyphFixObj(obj)
    if not (obj:IsA("TextLabel") or obj:IsA("TextButton")) then return end
    if not MH.glyphHooked[obj] then
        MH.glyphHooked[obj] = true
        obj:GetPropertyChangedSignal("Text"):Connect(function()
            local t = obj.Text
            local f = MH.glyphFixText(t)
            if f ~= t then obj.Text = f end
        end)
    end
    local t = obj.Text
    local f = MH.glyphFixText(t)
    if f ~= t then obj.Text = f end
end

-- Gắn bộ lọc cho menu (kể cả phần tử đã có sẵn lẫn phần tử tạo sau này)
for _, d in ipairs(screenGui:GetDescendants()) do MH.glyphFixObj(d) end
screenGui.DescendantAdded:Connect(MH.glyphFixObj)

local mainFrame = Instance.new("Frame")
mainFrame.Name = "MainFrame"
mainFrame.Size = UDim2.new(0, MH.W, 0, MH.H)
mainFrame.Position = UDim2.new(0.5, -MH.W / 2, 0.5, -MH.H / 2)
mainFrame.BackgroundColor3 = BANANA_BG
mainFrame.BackgroundTransparency = 0.15
mainFrame.BorderSizePixel = 0
mainFrame.ClipsDescendants = true
mainFrame.Visible = true
mainFrame.Parent = screenGui

-- MENU FAILSAFE: nếu một module farm phía dưới gặp lỗi runtime, không để
-- ScreenGui bị Enabled=false vô thời hạn (bình thường menu được bật ở cuối file).
task.delay(15, function()
    pcall(function()
        if screenGui and screenGui.Parent then
            screenGui.Enabled = true
            if mainFrame and not _G.MinhHubUserHidden then mainFrame.Visible = true end
            if toggleBtn then toggleBtn.Visible = true end
        end
    end)
end)
addCorner(mainFrame, 6)
do
    local winStroke = addStroke(mainFrame, BANANA_DARK, 1.3)
    winStroke.Transparency = 0.1
    local winGrad = Instance.new("UIGradient")
    winGrad.Color = ColorSequence.new(Color3.fromRGB(239, 193, 66), Color3.fromRGB(55, 45, 28))
    winGrad.Rotation = 45
    winGrad.Parent = winStroke

    pcall(function()
    -- Hoạ tiết nền vàng rất nhẹ, giữ bố cục tối giản kiểu Banana Cat Hub
    local function techRect(x, y, w, h, tr, name)
        local f = Instance.new("Frame")
        f.Name = name or "TechDeco"
        f.Position = UDim2.new(0, x, 0, y)
        f.Size = UDim2.new(0, w, 0, h)
        f.BackgroundColor3 = BANANA_YELLOW
        f.BackgroundTransparency = tr
        f.BorderSizePixel = 0
        f.Active = false
        f.Parent = mainFrame
        return f
    end
    for gx = 0, MH.W, 28 do techRect(gx, 0, 1, MH.H, 0.988, "TechGrid") end
    for gy = 0, MH.H, 28 do techRect(0, gy, MH.W, 1, 0.988, "TechGrid") end
    local scan = techRect(0, -50, MH.W, 50, 0.96, "TechScan")
    do
        local g = Instance.new("UIGradient")
        g.Rotation = 90
        g.Transparency = NumberSequence.new({
            NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.9, 0.95), NumberSequenceKeypoint.new(1, 0.8)})
        g.Parent = scan
    end
    local function bracket(right, bottom)
        local x0 = right and (MH.W - 6) or 6
        local y0 = bottom and (MH.H - 6) or 6
        techRect(right and x0 - 16 or x0, bottom and y0 - 2 or y0, 16, 2, 0.92, "TechBracket").ZIndex = 5
        techRect(right and x0 - 2 or x0, bottom and y0 - 16 or y0, 2, 16, 0.92, "TechBracket").ZIndex = 5
    end
    bracket(false, true) bracket(true, true)
    task.spawn(function()
        local RS = game:GetService("RunService")
        local t0 = os.clock()
        while mainFrame.Parent do
            local t = os.clock() - t0
            scan.Position = UDim2.new(0, 0, 0, -50 + ((t % 4) / 4) * (MH.H + 50))
            winGrad.Rotation = 45 + (t * 40) % 360
            RS.Heartbeat:Wait()
        end
    end)
    end)

    local menuScale = Instance.new("UIScale")
    menuScale.Name = "MenuScale"
    menuScale.Scale = 1
    menuScale.Parent = mainFrame
end

-- Thanh tiêu đề: tên hub nhỏ bên trái, 3 nút cửa sổ bên phải
local header = Instance.new("Frame")
header.Name = "Header"
header.Size = UDim2.new(1, 0, 0, MH.HEAD)
header.BackgroundColor3 = BANANA_SIDEBAR
header.BackgroundTransparency = 0.1
header.BorderSizePixel = 0
header.Parent = mainFrame

do
    local headLine = Instance.new("Frame")
    headLine.Name = "HeaderLine"
    headLine.Size = UDim2.new(1, 0, 0, 1)
    headLine.Position = UDim2.new(0, 0, 1, -1)
    headLine.BackgroundColor3 = BANANA_YELLOW
    headLine.BackgroundTransparency = 0.7
    headLine.BorderSizePixel = 0
    headLine.Parent = header
end

local headerTitle = Instance.new("TextLabel")
headerTitle.Size = UDim2.new(1, -90, 1, 0)
headerTitle.Position = UDim2.new(0, 42, 0, 0)
headerTitle.BackgroundTransparency = 1
headerTitle.Text = "<font color=\"#EFC142\">Minh Hub</font>  V2- Blox Fruit"
headerTitle.RichText = true
headerTitle.TextColor3 = Color3.fromRGB(235, 237, 245)
headerTitle.TextSize = 14
headerTitle.Font = Enum.Font.GothamBold
headerTitle.TextXAlignment = Enum.TextXAlignment.Center
headerTitle.Parent = header

local headerBanana = Instance.new("TextLabel")
headerBanana.Name = "BananaCatLogo"
headerBanana.Size = UDim2.fromOffset(28, 26)
headerBanana.Position = UDim2.fromOffset(6, 2)
headerBanana.BackgroundTransparency = 1
headerBanana.Text = "M"
headerBanana.TextSize = 18
headerBanana.Font = Enum.Font.GothamBlack
headerBanana.Parent = header

function MH.winBtn(text, xOff, size)
    local b = Instance.new("TextButton")
    b.Size = UDim2.new(0, 34, 1, 0)
    b.Position = UDim2.new(1, xOff, 0, 0)
    b.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
    b.BackgroundTransparency = 1
    b.Text = text
    b.TextColor3 = Color3.fromRGB(215, 218, 228)
    b.TextSize = size or 13
    b.Font = Enum.Font.GothamMedium
    b.AutoButtonColor = false
    b.Parent = header
    b.MouseEnter:Connect(function() b.BackgroundTransparency = 0.88 end)
    b.MouseLeave:Connect(function() b.BackgroundTransparency = 1 end)
    return b
end
local closeBtn    = MH.winBtn("✕", -34, 12)
MH.maxBtn = MH.winBtn("▢", -68, 14)
local minimizeBtn = MH.winBtn("—", -102, 13)

-- Thanh bên: logo lớn ở trên, danh sách tab bên dưới
local sidebar = Instance.new("ScrollingFrame")   -- cuộn được: nhiều tab không bị cắt mất
sidebar.ScrollBarThickness = 0
sidebar.AutomaticCanvasSize = Enum.AutomaticSize.Y
sidebar.CanvasSize = UDim2.new(0, 0, 0, 0)
sidebar.ScrollingDirection = Enum.ScrollingDirection.Y
sidebar.Name = "Sidebar"
sidebar.Size = UDim2.new(0, MH.SIDE, 1, -MH.HEAD)
sidebar.Position = UDim2.new(0, 0, 0, MH.HEAD)
sidebar.BackgroundColor3 = BANANA_SIDEBAR
sidebar.BackgroundTransparency = 0.15
sidebar.BorderSizePixel = 0
sidebar.Parent = mainFrame

do
    local sideLine = Instance.new("Frame")
    sideLine.Name = "SidebarLine"
    sideLine.Size = UDim2.new(0, 1, 1, -MH.HEAD)
    sideLine.Position = UDim2.new(0, MH.SIDE, 0, MH.HEAD)
    sideLine.BackgroundColor3 = BANANA_CARD_BORDER
    sideLine.BackgroundTransparency = 0.6
    sideLine.BorderSizePixel = 0
    sideLine.Parent = mainFrame -- KHÔNG đặt trong sidebar: sẽ bị UIListLayout xếp và đẩy hết tab ra ngoài
end

local sidebarList = Instance.new("UIListLayout")
sidebarList.Parent = sidebar
sidebarList.SortOrder = Enum.SortOrder.LayoutOrder
sidebarList.Padding = UDim.new(0, 4)
sidebarList.HorizontalAlignment = Enum.HorizontalAlignment.Center

local sidebarPadding = Instance.new("UIPadding")
sidebarPadding.PaddingTop = UDim.new(0, 6)
sidebarPadding.Parent = sidebar

do
    -- Logo lớn (chữ M cách điệu trong khung thoi) ở đầu thanh bên
    local logoWrap = Instance.new("Frame")
    logoWrap.Name = "LogoWrap"
    logoWrap.Size = UDim2.new(1, 0, 0, 0)
    logoWrap.LayoutOrder = -100
    logoWrap.BackgroundTransparency = 1
    logoWrap.Visible = false
    logoWrap.Parent = sidebar

    local diamond = Instance.new("Frame")
    diamond.AnchorPoint = Vector2.new(0.5, 0.5)
    diamond.Position = UDim2.new(0.5, 0, 0.5, 0)
    diamond.Size = UDim2.new(0, 62, 0, 62)
    diamond.Rotation = 45
    diamond.BackgroundTransparency = 1
    diamond.Parent = logoWrap
    local dStroke = addStroke(diamond, BANANA_YELLOW, 2)
    dStroke.Transparency = 0.1
    addCorner(diamond, 6)

    local logoText = Instance.new("TextLabel")
    logoText.Size = UDim2.new(1, 0, 1, 0)
    logoText.BackgroundTransparency = 1
    logoText.Text = "M"
    logoText.TextSize = 38
    logoText.Font = Enum.Font.GothamBlack
    logoText.TextColor3 = Color3.fromRGB(255, 255, 255)
    logoText.Parent = logoWrap
    local lg = Instance.new("UIGradient")
    lg.Color = ColorSequence.new(Color3.fromRGB(255, 255, 255), BANANA_YELLOW)
    lg.Rotation = 90
    lg.Parent = logoText
end

-- Tiêu đề trang lớn + vùng nội dung bên phải
local pageTitle = Instance.new("TextLabel")
pageTitle.Name = "PageTitle"
pageTitle.Size = UDim2.new(1, -(MH.SIDE + 30), 0, 26)
pageTitle.Position = UDim2.new(0, MH.SIDE + 16, 0, MH.HEAD + 8)
pageTitle.BackgroundTransparency = 1
pageTitle.Text = "Farm"
pageTitle.TextColor3 = Color3.fromRGB(255, 255, 255)
pageTitle.TextSize = 20
pageTitle.Font = Enum.Font.GothamBlack
pageTitle.TextXAlignment = Enum.TextXAlignment.Left
pageTitle.Parent = mainFrame

do
    local titleUnderline = Instance.new("Frame")
    titleUnderline.Name = "TitleUnderline"
    titleUnderline.Size = UDim2.new(0, 0, 0, 0)
    titleUnderline.BackgroundTransparency = 1
    titleUnderline.Visible = false
    titleUnderline.Parent = mainFrame
end

local pagesFolder = Instance.new("Frame")
pagesFolder.Name = "Pages"
pagesFolder.Size = UDim2.new(1, -(MH.SIDE + 24), 1, -(MH.HEAD + 54))
pagesFolder.Position = UDim2.new(0, MH.SIDE + 12, 0, MH.HEAD + 42)
pagesFolder.BackgroundTransparency = 1
pagesFolder.Parent = mainFrame

local tabs = {}
local function createTab(tabName, iconText, isDefault)
    local tabLabel = ({Farm = "Farming", Boss = "Stack Farming", Gacha = "Farming Other", Shop = "Shop", Config = "Setting Farm", Skills = "Hold and Select Skill", Status = "Status And Server"})[tabName] or tabName
    local tabBtn = Instance.new("TextButton")
    tabBtn.Size = UDim2.new(1, -20, 0, 28)
    tabBtn.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
    tabBtn.BackgroundTransparency = isDefault and 0.86 or 1
    tabBtn.AutoButtonColor = false
    tabBtn.Text = tabLabel
    tabBtn.TextColor3 = isDefault and Color3.fromRGB(255, 255, 255) or Color3.fromRGB(165, 168, 180)
    tabBtn.Font = Enum.Font.GothamSemibold
    tabBtn.TextSize = 12
    tabBtn.TextXAlignment = Enum.TextXAlignment.Left
    tabBtn.Parent = sidebar
    addCorner(tabBtn, 3)

    local tabPad = Instance.new("UIPadding")
    tabPad.PaddingLeft = UDim.new(0, 34)
    tabPad.Parent = tabBtn

    -- biểu tượng đơn sắc bên trái tên tab
    do
        local iconMap = {Farm = "M", Boss = "B", Gacha = "G", Shop = "S", Config = "C", Status = "T"}
        local ic = Instance.new("TextLabel")
        ic.Size = UDim2.new(0, 22, 1, 0)
        ic.Position = UDim2.new(0, -26, 0, 0)
        ic.BackgroundTransparency = 1
        ic.Text = iconMap[tabName] or "-"
        ic.TextColor3 = BANANA_YELLOW
        ic.TextSize = 14
        ic.Font = Enum.Font.GothamBold
        ic.Active = false
        ic.Visible = false
        ic.Parent = tabBtn
    end

    -- thanh vàng nhỏ bên trái tab đang chọn
    local indicator = Instance.new("Frame")
    indicator.Size = UDim2.new(0, 3, 0, 16)
    indicator.AnchorPoint = Vector2.new(0, 0.5)
    indicator.Position = UDim2.new(0, -10, 0.5, 0)
    indicator.BackgroundColor3 = BANANA_YELLOW
    indicator.BorderSizePixel = 0
    indicator.Visible = isDefault
    indicator.Parent = tabBtn
    addCorner(indicator, 2)

    local page = Instance.new("ScrollingFrame")
    page.Name = tabName .. "Page"
    page.Size = UDim2.new(1, 0, 1, 0)
    page.BackgroundTransparency = 1
    page.BorderSizePixel = 0
    page.ScrollBarThickness = 2
    page.ScrollBarImageColor3 = Color3.fromRGB(120, 126, 142)
    -- Tự tăng vùng cuộn theo toàn bộ các thẻ; nếu không, các mục ở cuối Shop
    -- (Electric Claw, Dragon Talon, Godhuman, Sanguine Art) sẽ nằm ngoài vùng nhìn thấy.
    page.AutomaticCanvasSize = Enum.AutomaticSize.Y
    page.CanvasSize = UDim2.new(0, 0, 0, 0)
    page.ScrollingDirection = Enum.ScrollingDirection.Y
    page.Visible = isDefault
    page.Parent = pagesFolder

    local pageLayout = Instance.new("UIListLayout")
    pageLayout.Parent = page
    pageLayout.SortOrder = Enum.SortOrder.LayoutOrder
    pageLayout.Padding = UDim.new(0, 5)
    pageLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center

    local pagePadding = Instance.new("UIPadding")
    pagePadding.PaddingRight = UDim.new(0, 8)
    pagePadding.Parent = page

    if isDefault then pageTitle.Text = tabLabel end

    tabBtn.MouseEnter:Connect(function()
        if not page.Visible then
            TweenService:Create(tabBtn, TweenInfo.new(0.12), {TextColor3 = Color3.fromRGB(235, 237, 245), BackgroundTransparency = 0.95}):Play()
        end
    end)
    tabBtn.MouseLeave:Connect(function()
        if not page.Visible then
            TweenService:Create(tabBtn, TweenInfo.new(0.12), {TextColor3 = Color3.fromRGB(165, 168, 180), BackgroundTransparency = 1}):Play()
        end
    end)

    tabBtn.MouseButton1Click:Connect(function()
        if page.Visible then return end
        for _, data in pairs(tabs) do
            data.Page.Visible = false
            data.Indicator.Visible = false
            data.Button.TextColor3 = Color3.fromRGB(165, 168, 180)
            data.Button.BackgroundTransparency = 1
        end
        page.Position = UDim2.new(0, 16, 0, 0)
        page.Visible = true
        TweenService:Create(page, TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {Position = UDim2.new(0, 0, 0, 0)}):Play()
        indicator.Size = UDim2.new(0, 3, 0, 4)
        indicator.Visible = true
        TweenService:Create(indicator, TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {Size = UDim2.new(0, 3, 0, 16)}):Play()
        tabBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
        tabBtn.BackgroundTransparency = 0.86
        pageTitle.Text = tabLabel
    end)

    tabs[tabName] = {Button = tabBtn, Page = page, Indicator = indicator}
    return page
end

local farmPage     = createTab("Farm", "⚔️", true)
local bossPage     = createTab("Boss", "👑", false)
local gachaPage    = createTab("Gacha", "🎲", false)
local shopPage     = createTab("Shop", "🛒", false)
local settingsPage = createTab("Config", "⚙️", false)

-- =========================================================
-- VIETNAMESE / ENGLISH UI LANGUAGE
-- Dịch văn bản giao diện; không thay đổi logic farm hoặc dữ liệu game.
-- =========================================================
do
    local exactPairs = {
        {"Main", "Trang chính"},
        {"Farm", "Cày cuốc"},
        {"Multi Farm", "Farm nhiều mục tiêu"},
        {"Items", "Vật phẩm"},
        {"Farm Settings", "Cài đặt Farm"},
        {"Config", "Cài đặt"},
        {"Shop", "Cửa hàng"},
        {"Status", "Trạng thái"},
        {"Weapon & Distance", "Vũ khí & Khoảng cách"},
        {"Fast Attack", "Đánh nhanh"},
        {"Haki & Race", "Haki & Tộc"},
        {"Misc", "Khác"},
        {"Redeem Code", "Đổi Code"},
        {"Server Stats", "Thống kê máy chủ"},
        {"Server Events", "Sự kiện máy chủ"},
        {"Local Stats", "Thống kê nhân vật"},
        {"Server Time", "Thời gian máy chủ"},
        {"Players", "Người chơi"},
        {"Sea & Night", "Biển & Ban đêm"},
        {"Moon", "Mặt trăng"},
        {"Event Islands (Mirage / Prehistoric / Kitsune)", "Đảo sự kiện (Mirage / Prehistoric / Kitsune)"},
        {"Fruits on the ground", "Trái ác quỷ trên đất"},
        {"Spawned Bosses", "Boss đang xuất hiện"},
        {"Elite Progress", "Tiến độ Elite"},
        {"Character (Level / Beli / Fragments)", "Nhân vật (Level / Beli / Fragments)"},
        {"Auto Farm", "Tự động Farm"},
        {"Auto Quest", "Tự động nhận nhiệm vụ"},
        {"Auto Farm Material", "Tự động farm nguyên liệu"},
        {"Auto Farm Boss", "Tự động farm Boss"},
        {"Auto Elite Hunter", "Săn Elite tự động"},
        {"Auto Farm Chest", "Tự động farm rương"},
        {"Auto Random Bones", "Tự động đổi Bones"},
        {"Auto Store Fruit", "Tự động cất Trái"},
        {"Auto Collect Fruit", "Tự động nhặt Trái"},
        {"Auto Buy Random Fruit", "Tự động mua Trái ngẫu nhiên"},
        {"Fast Attack", "Đánh nhanh"},
        {"Auto Buso Haki", "Tự động Haki Vũ Trang"},
        {"Auto Observation Haki", "Tự động Haki Quan Sát"},
        {"Remove Fog", "Xóa sương mù"},
        {"Auto Race V3", "Tự động Tộc V3"},
        {"Auto Race V4", "Tự động Tộc V4"},
        {"Anti AFK", "Chống AFK"},
        {"Fast Attack Players", "Đánh nhanh người chơi"},
        {"Auto Fast Attack", "Tự động đánh nhanh"},
        {"Enter code (optional)", "Nhập code (tuỳ chọn)"},
        {"Leave blank = redeem all", "Để trống = nhập tất cả"},
        {"Click to redeem codes", "Nhấn Click để nhập code"},
        {"Search section or Func...", "Tìm mục hoặc chức năng..."},
        {"Disabled", "Đang tắt"},
        {"Enabled", "Đang bật"},
        {"Checking...", "Đang kiểm tra..."},
        {"Loading...", "Đang tải..."},
        {"Starting...", "Khởi động..."},
        {"Complete!", "Hoàn tất!"},

        {"Remove Fog", "Xóa sương mù"},
        {"Auto Select Team", "Tự động chọn phe"},
        {"🌐 Interface Language", "🌐 Language / Ngôn ngữ"},
        {"🍎 Stock: Regular Shop", "🍎 Stock: Shop Thường"},
        {"🍎 Regular Shop", "🍎 Shop Thường"},
        {"🏝 Mirage Island", "🏝 Đảo Bí Ẩn"},
        {"🏝️ Stock: Mirage Island", "🏝️ Stock: Đảo Bí Ẩn (Mirage)"},
        {"Farm Height (Flight Altitude)", "Độ cao Farm (Bay cao)"},
        {"Distance Farm Nearby Mobs", "Khoảng cách Farm quái gần"},
        {"Select Team", "Chọn phe / Select Team"},
        {"Select multiple stats (click to toggle)", "Chọn nhiều chỉ số (bấm để chọn/bỏ chọn)"},
        {"Points per allocation:", "Số điểm mỗi lần:"},
        {"Enter point amount", "Nhập số điểm"},
        {"Status: Ready", "Trạng thái: Sẵn sàng"},
        {"Status: Select at least one stat", "Trạng thái: Hãy chọn ít nhất 1 chỉ số"},
        {"Status: CommF_ not found", "Trạng thái: Không tìm thấy CommF_"},
        {"ADD SELECTED STATS", "CỘNG ĐIỂM ĐÃ CHỌN"},
        {"🥋 MELEE FIGHTING STYLE SHOP", "🥋 MUA VÕ CẬN CHIẾN"},
        {"Farming: ...", "Đang farm: ..."},
        {"Reading team information...", "Đang đọc thông tin phe..."},
        {"Current: ", "Hiện tại: "},
        {"  |  Target: ", "  |  Mục tiêu: "},
        {"\nStatus: ", "\nTrạng thái: "},
        {"No event islands currently exist", "Không có đảo sự kiện nào đang tồn tại"},
        {"No fruits on the ground", "Không có trái nào trên đất"},
        {"No bosses currently spawned", "Chưa có boss nào xuất hiện"},
        {"No data yet (open the Boss tab and wait a few seconds)", "Chưa có dữ liệu (mở tab Boss / đợi vài giây)"},
        {"Only available in Sea 3", "Chỉ có ở Sea 3"},
        {"Unable to read data", "Không đọc được"},
        {"FULL MOON", "TRĂNG TRÒN"},
        {"Night", "Ban đêm"},
        {"Day", "Ban ngày"},
        {"Unknown", "Không rõ"},
        {"Hunted: ", "Đã săn: "},
        {" fruits: ", " trái: "},
        {" / 500 mobs", " / 500 quái"},
        {"Server uptime", "thời gian server đã chạy"},
        {"Pirates", "Hải tặc"},
        {"Marines", "Hải quân"},
        {"Fighting Dough King", "Đang đánh Dough King"},
        {"Dough King defeated ✅", "Đã hạ Dough King ✅"},
        {"Farming Cake Land (counting 500 mobs)", "Farm Cake Land (đếm 500 quái)"},
        {"Missing God's Chalice -> running Elite Hunter to obtain one", "Thiếu God's Chalice -> đang chạy Elite Hunter để kiếm"},
        {"Exchanging for Sweet Chalice at Sweet Crafter", "Đang đổi Sweet Chalice ở Sweet Crafter"},
        {"Talking to drip_mama to summon Dough King", "Đang nói chuyện với drip_mama để gọi Dough King"},
        {"Sweet Crafter NPC not found (Chocolate Land)", "Không tìm thấy NPC Sweet Crafter (Chocolate Land)"},
        {"drip_mama NPC not found", "Không thấy NPC drip_mama"},
        {"Fighting Tyrant of the Skies", "Đang đánh Tyrant of the Skies"},
        {"Tyrant of the Skies defeated", "Đã hạ Tyrant of the Skies"},
        {"Fighting pirates", "Đang đánh hải tặc"},
    }

    -- Các cặp bên dưới được thay trong câu dài (theo thứ tự dài nhất trước).
    local phrasePairs = {
        {"Vũ khí: ", "Weapon: "},
        {"Tự động farm mục tiêu đã chọn", "Automatically farm the selected target"},
        {"Tự động nhận nhiệm vụ chuẩn theo cấp độ (Gồm cả Đảo Xương)", "Automatically accept level-appropriate quests (including Haunted Castle)"},
        {"Bay đến và diệt quái rớt nguyên liệu chọn", "Fly to and defeat mobs that drop the selected material"},
        {"Tự động bay đến vị trí & hạ gục Boss đã chọn", "Automatically travel to and defeat the selected Boss"},
        {"Tự nhận nhiệm vụ Elite & hạ Diablo / Urban / Deandre (Sea 3)", "Automatically accept Elite quests and defeat Diablo / Urban / Deandre (Sea 3)"},
        {"Nhặt rương khi các tác vụ ưu tiên cao hơn đang rảnh; tự tiếp tục sau khi farm xong", "Collect chests when higher-priority tasks are idle; resume after farming finishes"},
        {"Tự động dùng 50 Bones đổi quà ngẫu nhiên tại Death King", "Automatically spend 50 Bones for a random reward at Death King"},
        {"Tự động cất tất cả Trái Ác Quỷ trong kho đồ (Backpack) vào rương", "Automatically store all Devil Fruits from the Backpack into the chest"},
        {"Tự động bay tới nhặt Trái Ác Quỷ rơi trên map (nên bật kèm Auto Store Fruit)", "Automatically fly to collect dropped Devil Fruits (use with Auto Store Fruit)"},
        {"Thử mua từ xa; nếu server từ chối sẽ tự bay tới Zioles bấm mua. Game giới hạn 2 giờ/lần, cần Lv50+ - nên bật kèm Auto Store Fruit", "Try remote purchase; if rejected, fly to Zioles and buy. Limited to once every 2 hours, Lv. 50+ required; use with Auto Store Fruit"},
        {"Đánh siêu nhanh không delay cho cả Cận chiến, Kiếm & Trái ác quỷ", "Very fast, no-delay attacks for Melee, Sword, and Blox Fruit"},
        {"Tự động kích hoạt Haki Vũ Trang", "Automatically activate Armament Haki"},
        {"Tự động bật Haki Quan Sát / Instinct (Phím E)", "Automatically activate Observation Haki / Instinct (E key)"},
        {"Giảm Fog/Atmosphere để nhìn xa rõ hơn", "Reduce Fog/Atmosphere for clearer long-distance vision"},
        {"Tự động dùng skill Tộc V3 (Phím T)", "Automatically use the Race V3 skill (T key)"},
        {"Tự động bật Thức Tỉnh Tộc V4 (Phím Y)", "Automatically activate Race V4 awakening (Y key)"},
        {"Tự động chống văng game (Disconnect) khi treo máy", "Automatically prevent AFK disconnections"},
        {"Đánh nhanh cả người chơi gần đó, kết hợp cùng lúc với Fast Attack quái", "Fast-attack nearby players alongside mobs"},
        {"Tự bật Fast Attack khi bắt đầu farm và tự đánh khi có mục tiêu trong tầm", "Enable Fast Attack while farming and automatically attack targets in range"},
        {"Cộng điểm vào Demon Fruit", "Add points to Blox Fruit"},
        {"Cộng điểm vào Melee", "Add points to Melee"},
        {"Cộng điểm vào Defense", "Add points to Defense"},
        {"Cộng điểm vào Sword", "Add points to Sword"},
        {"Cộng điểm vào Gun", "Add points to Gun"},
        {"Nhập code (tuỳ chọn)", "Enter code (optional)"},
        {"Để trống = nhập tất cả", "Leave blank = redeem all"},
        {"Nhấn Click để nhập code", "Click to redeem codes"},
        {"Không có đảo sự kiện nào đang tồn tại", "No event islands currently exist"},
        {"Không có trái nào trên đất", "No fruits on the ground"},
        {"Chưa có boss nào xuất hiện", "No bosses currently spawned"},
        {"Chưa có dữ liệu", "No data yet"},
        {"Đang quét...", "Scanning..."},
        {"Đang tải...", "Loading..."},
        {"Đang kiểm tra...", "Checking..."},
        {"Đang tắt", "Disabled"},
        {"Đang bật", "Enabled"},
        {"Đang bay tới:", "Flying to:"},
        {"Mục tiêu: chưa có (đang tìm quái / di chuyển)", "Target: none (searching for mobs / moving)"},
        {"(thời gian server đã chạy)", "(server uptime)"},
        {"Đang nhập", "Redeeming"},
        {"Xong: đã gửi", "Done: submitted"},
        {"Xem kết quả ở F9", "check results in F9"},
        {"Xem F9 để biết code nào nhận được.", "Check F9 to see which codes were accepted."},
        {"Đã nhận quest", "Quest accepted"},
        {"Nhận quest thất bại", "Quest acceptance failed"},
        {"Tự động", "Automatically"},

        {"Trạng thái Cake Prince:", "Cake Prince Status:"},
        {"Cake Prince đã xuất hiện", "Cake Prince has appeared"},
        {"(lần ", "(attempt "},
        {"Cake Prince còn lại: ", "Cake Prince remaining: "},
        {"Đang kiểm tra cổng Cake Prince:", "Checking the Cake Prince portal:"},
        {"Đang farm mục tiêu:", "Farming target:"},
        {"Trái Ác Quỷ", "Devil Fruit"},
        {"Đảo Bí Ẩn", "Mirage Island"},
        {"Đang nhặt trái ác quỷ", "Collecting Devil Fruits"},
        {"Đang đánh Pirate Raid", "Fighting the Pirate Raid"},
        {"Đang farm Chest", "Collecting chests"},
        {"Không farm gì (tất cả đang tắt)", "No farming task running (all features are disabled)"},
        {"Đang farm:", "Farming:"},
        {"đang tìm quái", "searching for mobs"},
        {"đang bay tới", "flying to"},
        {"chờ boss xuất hiện", "waiting for the boss to spawn"},
        {"đang thử lại", "retrying"},
        {"đang kiểm tra", "checking"},
        {"Đã qua cổng", "Passed through the portal"},
        {"đang chờ tải/tìm boss", "waiting for the area to load / searching for the boss"},
        {"Đã xác nhận cổng Cake Prince mở — đang bay đến cổng...", "Cake Prince portal confirmed open — flying to the portal..."},
        {"Cổng không phản hồi sau 40s — đang kiểm tra / mở cổng lại...", "Portal did not respond after 40s — checking / reopening the portal..."},
        {"Đã gửi xác nhận mở cổng; chưa thấy trạng thái cổng mở nên tiếp tục farm Cake Land và kiểm tra lại...", "Portal-open request sent; the portal is not confirmed open yet, so continuing to farm Cake Land and checking again..."},
        {"Gửi lệnh mở cổng thất bại; tiếp tục farm Cake Land và sẽ thử lại.", "Failed to request portal opening; continuing to farm Cake Land and retrying."},
        {"Đủ điều kiện 500 quái — đang mở/xác minh cổng; chưa xác nhận thì tiếp tục farm Cake Land.", "500-mob requirement met — opening/verifying the portal; continue farming Cake Land until it is confirmed open."},
        {"Đã đủ điều kiện nhưng cổng chưa xác nhận mở — đang thử mở cổng...", "Requirements met but the portal is not confirmed open — trying to open it..."},
        {"Đã quay lại khu Cake Prince — đang tìm boss để đánh tiếp...", "Returned to the Cake Prince area — searching for the boss to continue..."},
        {"Đã qua cổng — đang chờ tải/tìm boss Cake Prince...", "Passed through the portal — waiting for the Cake Prince area to load / searching for the boss..."},
        {"Đã chết trong khu boss — hồi sinh xong sẽ quay lại cổng Cake Prince...", "Died in the boss area — returning to the Cake Prince portal after respawning..."},
        {"Đã chết khi farm Cake Land — hồi sinh xong tiếp tục farm và kiểm tra cổng.", "Died while farming Cake Land — will resume farming and check the portal after respawning."},
        {"Đang chui vào cổng Cake Prince", "Entering the Cake Prince portal"},
        {"chờ boss xuất hiện", "waiting for the boss to spawn"},
        {"Cổng đã được xác nhận — đang tìm cổng/boss Cake Prince...", "Portal confirmed — locating the Cake Prince portal/boss..."},
        {"Đang kiểm tra cổng Cake Prince", "Checking the Cake Prince portal"},
        {"Cake Prince còn lại: ", "Cake Prince progress remaining: "},
        {"Tự động farm mục tiêu đã chọn", "Automatically farm the selected target"},
        {"Tự động nhận nhiệm vụ chuẩn theo cấp độ", "Automatically accept level-appropriate quests"},
        {"Gom quái xung quanh", "Gather nearby mobs"},
        {"Đang bay tới:", "Flying to:"},
        {"Đang tìm quái", "Searching for mobs"},
        {"Đang farm:", "Farming:"},
        {"Đã gửi", "Sent"},
        {"Đã nhận quest", "Quest accepted"},
        {"Nhận quest thất bại", "Quest acceptance failed"},
        {"Đã hạ", "Defeated"},
        {"Đang nói chuyện", "Talking"},
        {"đang chờ", "waiting"},
        {"Mục tiêu:", "Target:"},
        {"Trạng thái:", "Status:"},
        {"Hiện tại:", "Current:"},
        {"Đã tới", "Reached"},
        {"Đang đánh", "Fighting"},
        {"Đang bay", "Flying"},
        {"Đang tải", "Loading"},
        {"Đang kiểm tra", "Checking"},
        {"Không tìm thấy", "Not found"},
        {"Chưa có dữ liệu", "No data yet"},
        {"Chưa có nhân vật", "Character not available"},
        {"Đang chờ", "Waiting"},
        {"Đã tắt", "Disabled"},
        {"Đã bật", "Enabled"},
        {"Chỉ dùng được ở Sea 3", "Only available in Sea 3"},
        {"Cần level 2450+ để farm quái Tiki Outpost", "Level 2450+ required to farm Tiki Outpost mobs"},
        {"Cần Level 2600 trở lên", "Level 2600 or higher required"},
        {"Đã nhặt:", "Collected:"},
        {"Thấy trái:", "Fruit found:"},
        {"Không có trái nào trên đất", "No fruits on the ground"},
        {"Nhặt rương khi các tác vụ ưu tiên cao hơn đang rảnh", "Collect chests when higher-priority tasks are idle"},
        {"Auto Farm đã tắt", "Auto Farm disabled"},
        {"đang farm mục tiêu", "farming the target"},
        {"Hãy tắt Auto Dough King trước khi bay mua võ.", "Disable Auto Dough King before traveling to purchase a fighting style."},
    }

    local exactText = {vi = {}, en = {}}
    for _, pair in ipairs(exactPairs) do
        local en, vi = pair[1], pair[2]
        exactText.en[vi] = en
        exactText.vi[en] = vi
    end

    table.sort(phrasePairs, function(a, b)
        local al = math.max(#a[1], #a[2])
        local bl = math.max(#b[1], #b[2])
        return al > bl
    end)

    -- Start with the saved preference when available; default to English.
    local currentLanguage = "en"
    pcall(function()
        local env = getgenv and getgenv()
        if env and (env.MinhHubLanguage == "vi" or env.MinhHubLanguage == "en") then
            currentLanguage = env.MinhHubLanguage
        end
    end)

    local function replacePlain(text, needle, replacement)
        if needle == "" then return text end
        local first = string.find(text, needle, 1, true)
        if not first then return text end
        local output, cursor = {}, 1
        while first do
            output[#output + 1] = string.sub(text, cursor, first - 1)
            output[#output + 1] = replacement
            cursor = first + #needle
            first = string.find(text, needle, cursor, true)
        end
        output[#output + 1] = string.sub(text, cursor)
        return table.concat(output)
    end

    local translationCache = {vi = {}, en = {}}
    local function translateText(original, language)
        if type(original) ~= "string" or original == "" then return original end
        local cached = translationCache[language][original]
        if cached ~= nil then return cached end
        local exact = exactText[language][original]
        if exact ~= nil then
            translationCache[language][original] = exact
            return exact
        end
        local value = original
        for _, pair in ipairs(phrasePairs) do
            local from, to
            if language == "en" then from, to = pair[1], pair[2]
            else from, to = pair[2], pair[1] end
            value = replacePlain(value, from, to)
        end
        translationCache[language][original] = value
        return value
    end

    local rawText = setmetatable({}, {__mode = "k"})
    local renderedText = setmetatable({}, {__mode = "k"})
    local rawPlaceholder = setmetatable({}, {__mode = "k"})
    local renderedPlaceholder = setmetatable({}, {__mode = "k"})
    local watched = setmetatable({}, {__mode = "k"})

    local function renderText(obj)
        if not obj or not obj.Parent then return end
        local original = rawText[obj]
        if original == nil then return end
        local output = translateText(original, currentLanguage)
        renderedText[obj] = output
        if obj.Text ~= output then obj.Text = output end
    end

    local function renderPlaceholder(obj)
        if not obj or not obj.Parent then return end
        local original = rawPlaceholder[obj]
        if original == nil then return end
        local output = translateText(original, currentLanguage)
        renderedPlaceholder[obj] = output
        if obj.PlaceholderText ~= output then obj.PlaceholderText = output end
    end

    local function watchTextObject(obj)
        if watched[obj] then return end
        if obj:IsA("TextLabel") or obj:IsA("TextButton") then
            watched[obj] = true
            rawText[obj] = obj.Text
            obj:GetPropertyChangedSignal("Text"):Connect(function()
                local value = obj.Text
                if renderedText[obj] ~= nil and value == renderedText[obj] then return end
                rawText[obj] = value
                renderText(obj)
            end)
            renderText(obj)
        elseif obj:IsA("TextBox") then
            watched[obj] = true
            rawPlaceholder[obj] = obj.PlaceholderText
            obj:GetPropertyChangedSignal("PlaceholderText"):Connect(function()
                local value = obj.PlaceholderText
                if renderedPlaceholder[obj] ~= nil and value == renderedPlaceholder[obj] then return end
                rawPlaceholder[obj] = value
                renderPlaceholder(obj)
            end)
            renderPlaceholder(obj)
        end
    end

    for _, obj in ipairs(screenGui:GetDescendants()) do
        watchTextObject(obj)
    end
    screenGui.DescendantAdded:Connect(watchTextObject)

    local languageCard = Instance.new("Frame")
    languageCard.Name = "LanguageSelectorCard"
    languageCard.Size = UDim2.new(1, 0, 0, 48)
    languageCard.BackgroundColor3 = BANANA_CARD
    languageCard.LayoutOrder = -100
    languageCard.Parent = settingsPage
    addCorner(languageCard, 8)
    addStroke(languageCard, BANANA_CARD_BORDER, 1.2)

    local languageTitle = Instance.new("TextLabel")
    languageTitle.Name = "LanguageTitle"
    languageTitle.Size = UDim2.new(1, -190, 1, 0)
    languageTitle.Position = UDim2.new(0, 10, 0, 0)
    languageTitle.BackgroundTransparency = 1
    languageTitle.Text = "🌐 Interface Language"
    languageTitle.TextColor3 = Color3.fromRGB(255, 255, 255)
    languageTitle.TextSize = 12
    languageTitle.Font = Enum.Font.GothamBold
    languageTitle.TextXAlignment = Enum.TextXAlignment.Left
    languageTitle.Parent = languageCard

    local function makeLanguageButton(name, caption, xOffset, width)
        local button = Instance.new("TextButton")
        button.Name = name
        button.Size = UDim2.new(0, width, 0, 28)
        button.Position = UDim2.new(1, xOffset, 0.5, -14)
        button.BackgroundColor3 = BANANA_SIDEBAR
        button.BorderSizePixel = 0
        button.AutoButtonColor = false
        button.Text = caption
        button.TextColor3 = Color3.fromRGB(225, 227, 235)
        button.TextSize = 10
        button.Font = Enum.Font.GothamBold
        button.Parent = languageCard
        addCorner(button, 6)
        addStroke(button, BANANA_CARD_BORDER, 1)
        return button
    end

    local vietnameseButton = makeLanguageButton("VietnameseLanguageButton", "🇻🇳 Tiếng Việt", -180, 84)
    vietnameseButton.Visible = true
    local englishButton = makeLanguageButton("EnglishLanguageButton", "🇬🇧 English", -90, 84)

    local function refreshLanguageButtons()
        vietnameseButton.BackgroundColor3 = currentLanguage == "vi" and BANANA_YELLOW or BANANA_SIDEBAR
        englishButton.BackgroundColor3 = currentLanguage == "en" and BANANA_YELLOW or BANANA_SIDEBAR
        vietnameseButton.TextColor3 = currentLanguage == "vi" and Color3.fromRGB(255, 255, 255) or Color3.fromRGB(190, 194, 205)
        englishButton.TextColor3 = currentLanguage == "en" and Color3.fromRGB(255, 255, 255) or Color3.fromRGB(190, 194, 205)
    end

    local function setLanguage(language)
        if language ~= "en" and language ~= "vi" then return end
        currentLanguage = language
        pcall(function()
            local env = getgenv and getgenv()
            if env then env.MinhHubLanguage = language end
        end)
        -- Xoá cache để các chuỗi hiện tại được dựng lại theo ngôn ngữ mới.
        table.clear(translationCache.vi)
        table.clear(translationCache.en)
        for obj in pairs(rawText) do renderText(obj) end
        for obj in pairs(rawPlaceholder) do renderPlaceholder(obj) end
        refreshLanguageButtons()
    end

    vietnameseButton.MouseButton1Click:Connect(function() setLanguage("vi") end)
    englishButton.MouseButton1Click:Connect(function() setLanguage("en") end)
    setLanguage(currentLanguage)
end

do
    local searchWrap = Instance.new("Frame")
    searchWrap.Name = "SearchWrap"
    searchWrap.Size = UDim2.new(0.92, 0, 0, 30)
    searchWrap.LayoutOrder = -90
    searchWrap.BackgroundColor3 = BANANA_CARD
    searchWrap.Visible = true
    searchWrap.Parent = sidebar
    addCorner(searchWrap, 8)
    addStroke(searchWrap, BANANA_CARD_BORDER, 1)

    local searchIcon = Instance.new("TextLabel")
    searchIcon.Size = UDim2.new(0, 24, 1, 0)
    searchIcon.Position = UDim2.new(0, 4, 0, 0)
    searchIcon.BackgroundTransparency = 1
    searchIcon.Text = "🔍"
    searchIcon.TextSize = 12
    searchIcon.Font = Enum.Font.Gotham
    searchIcon.Parent = searchWrap

    local searchBox = Instance.new("TextBox")
    searchBox.Size = UDim2.new(1, -32, 1, 0)
    searchBox.Position = UDim2.new(0, 28, 0, 0)
    searchBox.BackgroundTransparency = 1
    searchBox.PlaceholderText = "Search section or Func..."
    searchBox.PlaceholderColor3 = Color3.fromRGB(150, 150, 160)
    searchBox.Text = ""
    searchBox.TextColor3 = Color3.fromRGB(255, 255, 255)
    searchBox.TextSize = 11
    searchBox.Font = Enum.Font.GothamMedium
    searchBox.TextXAlignment = Enum.TextXAlignment.Left
    searchBox.ClearTextOnFocus = false
    searchBox.Parent = searchWrap

    searchBox:GetPropertyChangedSignal("Text"):Connect(function()
        local q = string.lower(searchBox.Text)
        for name, data in pairs(tabs) do
            data.Button.Visible = (q == "") or (string.find(string.lower(name), q, 1, true) ~= nil)
        end
    end)
end

local function createToggleFeature(parentPage, featureId, title, subTitle, layoutOrder, defaultState, callback)
    local hasSub = subTitle ~= nil and subTitle ~= ""
    local card = Instance.new("Frame")
    card.Size = UDim2.new(1, 0, 0, hasSub and 50 or 36)
    card.BackgroundColor3 = BANANA_CARD
    card.BackgroundTransparency = 0.3
    card.LayoutOrder = layoutOrder
    card.Parent = parentPage
    addCorner(card, 6)
    local cardStroke = addStroke(card, defaultState and BANANA_YELLOW or BANANA_CARD_BORDER, 1)
    cardStroke.Transparency = defaultState and 0.45 or 0.7

    local mainText = Instance.new("TextLabel")
    mainText.Size = UDim2.new(1, -60, 0, hasSub and 20 or 36)
    mainText.Position = UDim2.new(0, 12, 0, hasSub and 6 or 0)
    mainText.BackgroundTransparency = 1
    mainText.Text = title
    mainText.TextColor3 = defaultState and Color3.fromRGB(255, 255, 255) or Color3.fromRGB(205, 205, 212)
    mainText.TextSize = 12
    mainText.Font = Enum.Font.GothamMedium
    mainText.TextXAlignment = Enum.TextXAlignment.Left
    mainText.Parent = card

    if hasSub then
        local subText = Instance.new("TextLabel")
        subText.Size = UDim2.new(1, -60, 0, 16)
        subText.Position = UDim2.new(0, 12, 0, 28)
        subText.BackgroundTransparency = 1
        subText.Text = subTitle
        subText.TextColor3 = Color3.fromRGB(140, 140, 156)
        subText.TextSize = 10
        subText.Font = Enum.Font.Gotham
        subText.TextXAlignment = Enum.TextXAlignment.Left
        subText.Parent = card
    end

    local checkBox = Instance.new("Frame")
    checkBox.Size = UDim2.new(0, 20, 0, 20)
    checkBox.Position = UDim2.new(1, -32, 0.5, -10)
    checkBox.BackgroundColor3 = BANANA_SIDEBAR
    checkBox.Parent = card
    addCorner(checkBox, 5)
    addStroke(checkBox, BANANA_YELLOW, 2)

    local checkFill = Instance.new("Frame")
    checkFill.AnchorPoint = Vector2.new(0.5, 0.5)
    checkFill.Position = UDim2.new(0.5, 0, 0.5, 0)
    checkFill.Size = defaultState and UDim2.new(0, 12, 0, 12) or UDim2.new(0, 0, 0, 0)
    checkFill.BackgroundColor3 = BANANA_YELLOW
    checkFill.Parent = checkBox
    addCorner(checkFill, 3)

    local isToggled = defaultState
    local function setToggleState(state)
        isToggled = state
        TweenService:Create(checkFill, TweenInfo.new(0.16, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
            {Size = isToggled and UDim2.new(0, 12, 0, 12) or UDim2.new(0, 0, 0, 0)}):Play()
        TweenService:Create(cardStroke, TweenInfo.new(0.16), {
            Color = isToggled and BANANA_YELLOW or BANANA_CARD_BORDER,
            Transparency = isToggled and 0.45 or 0.7,
        }):Play()
        TweenService:Create(mainText, TweenInfo.new(0.16), {
            TextColor3 = isToggled and Color3.fromRGB(255, 255, 255) or Color3.fromRGB(205, 205, 212),
        }):Play()
    end

    local clickArea = Instance.new("TextButton")
    clickArea.Size = UDim2.new(1, 0, 1, 0)
    clickArea.BackgroundTransparency = 1
    clickArea.Text = ""
    clickArea.Parent = card

    clickArea.MouseEnter:Connect(function()
        TweenService:Create(card, TweenInfo.new(0.12), {BackgroundColor3 = Color3.fromRGB(48, 45, 37)}):Play()
    end)
    clickArea.MouseLeave:Connect(function()
        TweenService:Create(card, TweenInfo.new(0.12), {BackgroundColor3 = BANANA_CARD}):Play()
    end)

    clickArea.MouseButton1Click:Connect(function()
        isToggled = not isToggled
        setToggleState(isToggled)
        callback(isToggled)
    end)

    if featureId then
        toggleUpdateFuncs[featureId] = setToggleState
    end
    -- đăng ký để nút ✕ (xóa menu) tắt được mọi chức năng đang bật
    Q.allToggles = Q.allToggles or {}
    Q.allToggles[#Q.allToggles + 1] = {
        isOn = function() return isToggled end,
        off = function() setToggleState(false) callback(false) end,
    }
end

-- TRẠNG THÁI CAKE PRINCE
local cakeStatusCard = Instance.new("Frame")
cakeStatusCard.Size = UDim2.new(1, 0, 0, 44)
cakeStatusCard.BackgroundColor3 = BANANA_CARD
cakeStatusCard.LayoutOrder = 0
cakeStatusCard.Parent = nil -- Ẩn thẻ trạng thái Cake Prince khỏi giao diện
addCorner(cakeStatusCard, 8)
addStroke(cakeStatusCard, Color3.fromRGB(255, 170, 0), 1.2)

local cakeStatusText = Instance.new("TextLabel")
cakeStatusText.Size = UDim2.new(1, -24, 1, 0)
cakeStatusText.Position = UDim2.new(0, 12, 0, 0)
cakeStatusText.BackgroundTransparency = 1
cakeStatusText.Text = "🎂 Cake Prince Status: Checking..."
cakeStatusText.TextColor3 = Color3.fromRGB(255, 215, 0)
cakeStatusText.TextSize = 12
cakeStatusText.Font = Enum.Font.GothamBold
cakeStatusText.TextXAlignment = Enum.TextXAlignment.Left
cakeStatusText.Parent = cakeStatusCard

local isCakePrinceReady = false
-- Chỉ true khi phản hồi xác nhận portal đã mở, boss đã xuất hiện, hoặc nhân vật đã vào Dimensional Shift.
-- Đủ 500 quái / nhận câu hỏi mở cổng KHÔNG đồng nghĩa portal đã mở.
Q.cakePortalOpen = Q.cakePortalOpen or false
-- Thời điểm gần nhất nhân vật đã thử đi vào cổng Cake Prince.
local cakePortalEntryAt = 0
-- Giữ trạng thái đã chuyển qua cổng để vòng farm không bay ngược về tọa độ cổng
-- trong lúc khu vực boss đang tải hoặc model boss chưa được stream vào client.
Q.cakePortalTransitioned = Q.cakePortalTransitioned or false
Q.cakePortalWaitPos = Q.cakePortalWaitPos or nil
Q.cakePortalTransitionedAt = Q.cakePortalTransitionedAt or 0
Q.cakeBossSeenInBossArea = Q.cakeBossSeenInBossArea or false
-- Được bật khi người chơi chết trong lúc farm Cake Prince. Giữ trạng thái này
-- để sau khi hồi sinh vẫn quay lại cổng, không bị chuyển nhầm về farm quái Cake Land.
Q.cakeReturnAfterDeath = Q.cakeReturnAfterDeath or false

-- BOSS CAKE PRINCE / DOUGH KING ĐÃ CHẾT (hoặc dimension đã biến mất): reset NGAY toàn bộ trạng thái cổng/boss.
-- Lỗi cũ: sau khi hạ boss, script vẫn "giữ vị trí cũ của boss" tối đa 25s; dimension biến mất nên vị trí đó là
-- khoảng không -> nhân vật bay lên/ra ngoài hư không. Giờ reset tức thì rồi quay lại farm Cake Land bình thường.
Q.cakeDoneAt = 0
function Q.cakeBossDone(reason)
    if tick() - Q.cakeDoneAt < 3 then return end
    -- chỉ coi là xong khi thực sự đã tới/đang trong lượt boss (tránh reset nhầm lúc mới triệu hồi)
    if not (Q.cakePortalTransitioned or Q.cakeBossSeenInBossArea or Q.cakeBossSeen) then return end
    Q.cakeDoneAt = tick()
    Q.cakeBossSeen = false
    Q.cakeBossSeenAt = 0
    Q.cakeLatchUntil = 0
    Q.cakeNeedSummon = false
    Q.cakePortalOpen = false
    isCakePrinceReady = false
    EH.cakeLeft = nil
    cakePortalEntryAt = 0
    Q.cakeTry = 0
    Q.cakeLastTouch = 0
    Q.cakeGateSince = nil
    Q.cakePortalTransitioned = false
    Q.cakePortalWaitPos = nil
    Q.cakePortalTransitionedAt = 0
    Q.cakeBossSeenInBossArea = false
    Q.cakeReturnAfterDeath = false
    Q._cakeBossCache = nil
    Q.cakeLastBossPos = nil
    Q.cakeSummonBlockUntil = tick() + 20
    Q.cakeIgnoreOpenUntil = tick() + 60   -- 60s tới: bỏ qua phản hồi 'cổng đang mở' cũ của server, chỉ tin boss sống thật
    targetEnemy = nil
    pcall(stopAllFlying)
    pcall(function() cakeStatusText.Text = "✅ Đã hạ boss — quay lại farm quái Cake Land." end)
    print("[CakePrince] Boss xong (" .. tostring(reason) .. "): reset trạng thái, quay lại farm Cake Land")
end

-- Nghe thông báo "The dimension has disappeared" của game (xuất hiện ngay sau khi boss chết)
_G.MHSpawn(function()
    local pg = LocalPlayer:WaitForChild("PlayerGui", 30)
    if not pg then return end
    local function check(d)
        if d:IsA("TextLabel") or d:IsA("TextButton") then
            local function look()
                local t = string.lower(d.Text or "")
                if t ~= "" and string.find(t, "dimension has disappeared", 1, true) then
                    Q.cakeBossDone("dimension disappeared")
                end
            end
            look()
            d:GetPropertyChangedSignal("Text"):Connect(look)
        end
    end
    pg.DescendantAdded:Connect(function(d) pcall(check, d) end)
end)

-- Trạng thái riêng cho Bones để biết script đang tìm quái, di chuyển hay đang đánh.
Q.BonesFarm = Q.BonesFarm or { status = "Disabled", label = nil }
function Q.BonesFarm.setStatus(status)
    status = tostring(status or "Disabled")
    if Q.BonesFarm.status == status then return end
    Q.BonesFarm.status = status
    if Q.BonesFarm.label then
        pcall(function() Q.BonesFarm.label.Text = "💀 Farm Bones: " .. status end)
    end
end
;(function()
    local card = Instance.new("Frame")
    card.Name = "BonesFarmStatusCard"
    card.Size = UDim2.new(1, 0, 0, 38)
    card.BackgroundColor3 = BANANA_CARD
    card.LayoutOrder = 1
    card.Parent = nil -- Ẩn thẻ trạng thái Farm Bones khỏi giao diện
    addCorner(card, 8)
    addStroke(card, Color3.fromRGB(190, 195, 215), 1.1)

    local label = Instance.new("TextLabel")
    label.Size = UDim2.new(1, -24, 1, 0)
    label.Position = UDim2.new(0, 12, 0, 0)
    label.BackgroundTransparency = 1
    label.Text = "💀 Farm Bones: Disabled"
    label.TextColor3 = Color3.fromRGB(220, 225, 240)
    label.TextSize = 12
    label.Font = Enum.Font.GothamBold
    label.TextXAlignment = Enum.TextXAlignment.Left
    label.Parent = card
    Q.BonesFarm.label = label
end)()

-- Tìm boss Cake Prince / Dough King đang sống. Ưu tiên Enemies, đồng thời dự phòng
-- trường hợp model boss được đặt ở folder khác trong Workspace. Quét có cache để tránh lag.
function Q.FindLiveCakeBoss()
    local now = tick()
    local function isLiveBoss(mob)
        if typeof(mob) ~= "Instance" or not mob:IsA("Model") then return false end
        local name = string.lower(mob.Name)
        if not (string.find(name, "cake prince", 1, true) or string.find(name, "dough king", 1, true)) then
            return false
        end
        local hum = mob:FindFirstChildOfClass("Humanoid")
        local root = mob:FindFirstChild("HumanoidRootPart")
        return hum ~= nil and hum.Health > 0 and root ~= nil
    end

    local cached = Q._cakeBossCache
    if isLiveBoss(cached) then return cached end
    if now - (Q._cakeBossScanAt or 0) < 0.4 then return nil end
    Q._cakeBossScanAt = now
    -- Không xoá cache ngay: model boss có thể tạm thời mất HumanoidRootPart/Humanoid
    -- (stream / đổi phase). Chỉ xoá khi quét lại thật sự không thấy.
    local previous = cached
    Q._cakeBossCache = nil

    local enemies = workspace:FindFirstChild("Enemies")
    if enemies then
        for _, mob in ipairs(enemies:GetDescendants()) do
            if isLiveBoss(mob) then
                Q._cakeBossCache = mob
                return mob
            end
        end
    end

    -- Dự phòng: một số bản game/executor có thể stream model boss ngoài Enemies.
    -- Quét toàn Workspace tối đa khoảng một lần mỗi 1.5 giây khi Enemies không có boss.
    if now - (Q._cakeWorkspaceBossScanAt or 0) >= 1.5 then
        Q._cakeWorkspaceBossScanAt = now
        for _, mob in ipairs(workspace:GetDescendants()) do
            if isLiveBoss(mob) then
                Q._cakeBossCache = mob
                return mob
            end
        end
    end

    -- Boss vẫn còn trong workspace và còn máu nhưng vừa mất HumanoidRootPart (stream tạm thời):
    -- vẫn coi là đang sống, tránh script tưởng boss đã chết -> reset trạng thái.
    if typeof(previous) == "Instance" and previous.Parent then
        local pHum = previous:FindFirstChildOfClass("Humanoid")
        if pHum and pHum.Health > 0 and previous:FindFirstChild("HumanoidRootPart") then
            Q._cakeBossCache = previous
            return previous
        end
    end
    return nil
end

function Q.CakeHasLiveBoss()
    return Q.FindLiveCakeBoss() ~= nil
end

-- Chui vào cổng Cake Prince: mỗi 2.5s dịch chuyển nhẹ quanh tâm cổng (đổi vị trí mỗi lần để chắc chắn trúng vùng kích hoạt)
-- và firetouchinterest các part giống cổng/portal gần đó. Dừng khi boss xuất hiện (vòng farm chính sẽ đánh boss).
Q.cakeTry, Q.cakeLastTouch, Q.cakeParts, Q.cakePartsAt = 0, 0, {}, -100
function Q.cakeEnterGate(hrp)
    if not hrp or not hrp.Parent then return end
    -- Chỉ thử kích hoạt khi đã tới đúng khu vực cổng; tránh ghi nhận "đã vào cổng"
    -- trong lúc nhân vật còn đang bay từ đảo bánh tới.
    if (hrp.Position - CAKE_PRINCE_GATE_POS).Magnitude > 24 then
        Q.cakeGateSince = nil
        return
    end
    if Q.CakeHasLiveBoss() then Q.cakeGateSince = nil end
    if not Q.cakeGateSince then Q.cakeGateSince = tick() end
    -- WATCHDOG: đứng ở cổng quá 40 giây mà boss không xuất hiện và chưa qua cổng
    -- (cổng chưa mở / boss đã chết lúc mình chết / cổng đóng) -> reset trạng thái và gửi lệnh mở cổng lại,
    -- thay vì lặp chui cổng vô hạn.
    if tick() - Q.cakeGateSince > 40 and not Q.CakeHasLiveBoss() and not Q.cakePortalTransitioned then
        Q.cakeGateSince = nil
        Q.cakeReturnAfterDeath = false
        Q.cakeBossSeen = false
        Q.cakePortalOpen = false
        Q.cakeLatchUntil = 0
        Q.cakeNeedSummon = true
        Q.cakeSummonAt = 0
        isCakePrinceReady = false
        cakePortalEntryAt = 0
        Q.cakeTry = 0
        Q.cakePortalTransitioned = false
        Q._cakeBossCache = nil
        cakeStatusText.Text = "♻️ Cổng không phản hồi sau 40s — đang kiểm tra / mở cổng lại..."
        print("[CakePrince] Kẹt ở cổng 40s không có boss; reset và mở cổng lại")
        return
    end
    hrp.AssemblyLinearVelocity = Vector3.zero
    hrp.AssemblyAngularVelocity = Vector3.zero
    if tick() - Q.cakeLastTouch < 2.5 then return end
    Q.cakeLastTouch = tick()
    Q.cakeTry = Q.cakeTry + 1
    if cakePortalEntryAt == 0 then
        cakePortalEntryAt = tick()
        Q.cakePortalTransitioned = false
        Q.cakePortalWaitPos = nil
        Q.cakePortalTransitionedAt = 0
        Q.cakeBossSeenInBossArea = false
    end

    local offsets = {Vector3.new(0, 1, 0), Vector3.new(0, 1, -8), Vector3.new(0, 1, 8), Vector3.new(8, 1, 0), Vector3.new(-8, 1, 0)}
    local off = offsets[((Q.cakeTry - 1) % #offsets) + 1]
    hrp.CFrame = CFrame.new(CAKE_PRINCE_GATE_POS + off)

    if typeof(firetouchinterest) == "function" then
        if tick() - Q.cakePartsAt > 10 then
            Q.cakePartsAt = tick()
            Q.cakeParts = {}
            local map = workspace:FindFirstChild("Map")
            if map then
                for _, d in ipairs(map:GetDescendants()) do
                    if d:IsA("BasePart") and (d.Position - CAKE_PRINCE_GATE_POS).Magnitude <= 60 then
                        local n = string.lower(d.Name)
                        if string.find(n, "portal", 1, true) or string.find(n, "gate", 1, true) or string.find(n, "door", 1, true)
                            or string.find(n, "teleport", 1, true) or string.find(n, "enter", 1, true) or string.find(n, "whirlpool", 1, true) then
                            Q.cakeParts[#Q.cakeParts + 1] = d
                        end
                    end
                end
            end
        end
        for _, p in ipairs(Q.cakeParts) do
            if p.Parent then pcall(function() firetouchinterest(hrp, p, 0); firetouchinterest(hrp, p, 1) end) end
        end
    end
    cakeStatusText.Text = "🚪 Đang chui vào cổng Cake Prince (lần " .. Q.cakeTry .. ") — chờ boss xuất hiện..."
end

-- Đọc nhiều dạng phản hồi của CakePrinceSpawner, kể cả số 0 và tiến độ dạng a/b.
function Q.UpdateCakeSpawnerStatus(result)
    if result == nil then return end

    local raw = tostring(result)
    local lower = string.lower(raw)
    local current, total = string.match(raw, "(%d+)%s*/%s*(%d+)")
    local remaining

    if current and total then
        current, total = tonumber(current), tonumber(total)
        if current and total and total > 0 then
            remaining = math.max(0, total - current)
        end
    else
        remaining = tonumber(result) or tonumber(string.match(raw, "(%d+)"))
    end

    -- Những phản hồi này xác nhận cổng/dimension đã mở thật sự.
    -- Thêm "portal is already open" vì chuỗi này không khớp với "portal is open".
    local explicitlyOpen =
        string.find(lower, "portal is already open", 1, true) ~= nil
        or string.find(lower, "already open", 1, true) ~= nil
        or string.find(lower, "portal is open", 1, true) ~= nil
        or string.find(lower, "dimension is open", 1, true) ~= nil
        or string.find(lower, "dimension has spawned", 1, true) ~= nil
        or string.find(lower, "has appeared", 1, true) ~= nil
        or string.find(lower, "spawned", 1, true) ~= nil
        or string.find(lower, "ready to fight", 1, true) ~= nil
        or lower == "open"

    local explicitlyClosed =
        string.find(lower, "not open", 1, true) ~= nil
        or string.find(lower, "not spawned", 1, true) ~= nil
        or string.find(lower, "not ready", 1, true) ~= nil

    -- Đây chỉ là lời mời xác nhận "Yes", không phải bằng chứng cổng đã mở.
    local askPortal =
        string.find(lower, "do you want to open the portal", 1, true) ~= nil
        or string.find(lower, "open the portal now", 1, true) ~= nil
        or string.find(lower, "open portal", 1, true) ~= nil

    local liveBoss = Q.CakeHasLiveBoss()
    if raw ~= Q._cakeLastRaw then
        Q._cakeLastRaw = raw
        print("[CakePrince] Spawner trả về:", raw)   -- gửi dòng này cho dev nếu cổng/boss bị lỗi
    end
    -- Vừa hạ boss xong: server có thể còn trả lời kiểu "đã mở/spawned" -> không tin, tránh quay lại chờ cổng cũ.
    if not liveBoss and tick() < (Q.cakeIgnoreOpenUntil or 0) then
        explicitlyOpen = false
        Q.cakePortalOpen = false
        isCakePrinceReady = false
        Q.cakeNeedSummon = false
        EH.cakeLeft = remaining
        cakeStatusText.Text = "🎂 Vừa hạ boss — quay lại farm quái Cake Land."
        return
    end
    if liveBoss or (explicitlyOpen and not explicitlyClosed) then
        Q.cakePortalOpen = true
        Q.cakeNeedSummon = false
        Q.cakeLatchUntil = tick() + 150
        isCakePrinceReady = true
        EH.cakeLeft = 0
        cakeStatusText.Text = liveBoss
            and "👑 Cake Prince / Dough King đã xuất hiện — bay vào cổng để farm!"
            or "✅ Đã xác nhận cổng Cake Prince mở — đang bay đến cổng..."
        return
    end

    -- Chỉ gửi yêu cầu mở cổng khi chưa có một lượt portal/boss đã được xác nhận.
    local alreadyInRun = Q.cakePortalOpen
        or Q.cakePortalTransitioned
        or Q.cakeReturnAfterDeath
        or (Q.cakeBossSeen == true)
    if not alreadyInRun and (askPortal or (remaining ~= nil and remaining <= 0)) then
        Q.cakeNeedSummon = true
    end

    -- Không dùng bộ đếm 0 hoặc câu hỏi mở cổng để tự đánh dấu là cổng đã mở.

    if explicitlyClosed and not Q.cakePortalTransitioned and not Q.cakeReturnAfterDeath and not Q.cakeBossSeen then
        Q.cakePortalOpen = false
        alreadyInRun = false
    end

    isCakePrinceReady = alreadyInRun
    if isCakePrinceReady then
        EH.cakeLeft = 0
        cakeStatusText.Text = "✅ Cổng đã được xác nhận — đang tìm cổng/boss Cake Prince..."
    elseif remaining ~= nil then
        EH.cakeLeft = math.max(0, remaining)
        if EH.cakeLeft <= 0 or askPortal then
            cakeStatusText.Text = "🎂 Đủ điều kiện 500 quái — đang mở/xác minh cổng; chưa xác nhận thì tiếp tục farm Cake Land."
        else
            cakeStatusText.Text = "🎂 Cake Prince còn lại: " .. tostring(EH.cakeLeft) .. " / 500 con"
        end
    else
        EH.cakeLeft = nil
        if askPortal then
            cakeStatusText.Text = "🎂 Đã đủ điều kiện nhưng cổng chưa xác nhận mở — đang thử mở cổng..."
        else
            cakeStatusText.Text = "🎂 Đang kiểm tra cổng Cake Prince: " .. raw
        end
    end
end

_G.MHSpawn(function()
    while true do
        task.wait(4) -- chỉ kiểm tra định kỳ; không gọi remote liên tục theo từng frame
        pcall(function()
            -- Boss biến mất sau khi đã vào khu boss: coi như đã hạ -> reset ngay (không chờ 25s / không đứng giữ chỗ).
            if (Q.cakePortalTransitioned or Q.cakeBossSeenInBossArea) and not Q.CakeHasLiveBoss()
                and tick() - (Q.cakeBossSeenAt or 0) > 8 and not Q.cakeReturnAfterDeath then
                Q.cakeBossDone("boss missing")
            end
            -- WATCHDOG đứng yên: báo "cổng đã mở" nhưng không có boss và nhân vật đứng im >20s -> reset trạng thái.
            if autoFarmEnabled and selectedFarmTarget == "Cake Prince" and isCakePrinceReady
                and not Q.CakeHasLiveBoss() and not Q.cakePortalTransitioned and not Q.cakeReturnAfterDeath then
                local hrpW = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
                if hrpW then
                    local nearGate = (hrpW.Position - CAKE_PRINCE_GATE_POS).Magnitude <= 40
                    if Q._cakeIdlePos and (hrpW.Position - Q._cakeIdlePos).Magnitude < 12 and not nearGate then
                        if tick() - (Q._cakeIdleAt or tick()) > 20 then
                            Q._cakeIdleAt = nil; Q._cakeIdlePos = nil
                            Q.cakeBossSeen = false; Q.cakePortalOpen = false; isCakePrinceReady = false
                            Q.cakeLatchUntil = 0; Q.cakeNeedSummon = false; EH.cakeLeft = nil
                            cakePortalEntryAt = 0; Q.cakePortalWaitPos = nil
                            Q.cakeIgnoreOpenUntil = tick() + 30
                            targetEnemy = nil; pcall(stopAllFlying)
                            print("[CakePrince] Đứng yên >20s khi báo cổng mở nhưng không có boss -> reset, farm lại Cake Land")
                        end
                    else
                        Q._cakeIdlePos, Q._cakeIdleAt = hrpW.Position, tick()
                    end
                end
            else
                Q._cakeIdlePos, Q._cakeIdleAt = nil, nil
            end
            if Q.CakeHasLiveBoss() then
                Q.UpdateCakeSpawnerStatus("spawned")
                return
            end
            local remotes = ReplicatedStorage:FindFirstChild("Remotes")
            local commF = remotes and remotes:FindFirstChild("CommF_")
            if commF then
                local result = commF:InvokeServer("CakePrinceSpawner")
                Q.UpdateCakeSpawnerStatus(result)

                -- Chỉ chọn "Yes" khi Drip_mama cho mở cổng; không giả định lệnh gửi đi là mở thành công.
                -- Nếu server chưa xác nhận mở cổng, isCakePrinceReady vẫn false và vòng chính tiếp tục farm Cake Land.
                if Q.cakeNeedSummon and autoFarmEnabled and selectedFarmTarget == "Cake Prince" and World3
                    and not (Q.DK and Q.DK.on) and not Q.CakeHasLiveBoss()
                    and tick() >= (Q.cakeSummonBlockUntil or 0)
                    and not Q.cakeBossSeen and not Q.cakePortalTransitioned
                    and tick() - (Q.cakeSummonAt or 0) >= 8 then
                    Q.cakeSummonAt = tick()
                    Q.cakeSummonN = (Q.cakeSummonN or 0) + 1
                    Q.cakeNeedSummon = false
                    local okS, r2 = pcall(function()
                        return commF:InvokeServer("CakePrinceSpawner", true)
                    end)
                    if okS then
                        Q.UpdateCakeSpawnerStatus(r2)
                        if not isCakePrinceReady then
                            cakeStatusText.Text = "🎂 Đã gửi xác nhận mở cổng; chưa thấy trạng thái cổng mở nên tiếp tục farm Cake Land và kiểm tra lại..."
                            -- Cho phép thử lại nếu server vẫn trả lời rằng cần xác nhận mở cổng.
                            if r2 == nil then Q.cakeNeedSummon = true end
                        end
                    else
                        Q.cakeNeedSummon = true
                        cakeStatusText.Text = "⚠️ Gửi lệnh mở cổng thất bại; tiếp tục farm Cake Land và sẽ thử lại."
                    end
                    print("[CakePrince] Gửi lệnh mở cổng lần", Q.cakeSummonN, okS, r2)
                end
            end
        end)
    end
end)

-- TAB AUTO FARM CONTENT
local farmDropdownCard = Instance.new("Frame")
farmDropdownCard.Size = UDim2.new(1, 0, 0, 44)
farmDropdownCard.BackgroundColor3 = BANANA_CARD
farmDropdownCard.LayoutOrder = 11
farmDropdownCard.ClipsDescendants = true
farmDropdownCard.Parent = farmPage
addCorner(farmDropdownCard, 8)
addStroke(farmDropdownCard, BANANA_CARD_BORDER, 1.2)

local farmDropdownBtn = Instance.new("TextButton")
farmDropdownBtn.Size = UDim2.new(1, 0, 0, 44)
farmDropdownBtn.BackgroundTransparency = 1
farmDropdownBtn.Text = ""
farmDropdownBtn.Parent = farmDropdownCard

local farmDropdownLabel = Instance.new("TextLabel")
farmDropdownLabel.Size = UDim2.new(1, -45, 1, 0)
farmDropdownLabel.Position = UDim2.new(0, 12, 0, 0)
farmDropdownLabel.BackgroundTransparency = 1
farmDropdownLabel.Text = "Target: " .. selectedFarmTarget
farmDropdownLabel.TextColor3 = Color3.fromRGB(255, 255, 255)
farmDropdownLabel.TextSize = 12
farmDropdownLabel.Font = Enum.Font.GothamBold
farmDropdownLabel.TextXAlignment = Enum.TextXAlignment.Left
farmDropdownLabel.Parent = farmDropdownBtn

local farmArrow = Instance.new("TextLabel")
farmArrow.Size = UDim2.new(0, 35, 1, 0)
farmArrow.Position = UDim2.new(1, -35, 0, 0)
farmArrow.BackgroundTransparency = 1
farmArrow.Text = "▼"
farmArrow.TextColor3 = BANANA_YELLOW
farmArrow.TextSize = 12
farmArrow.Font = Enum.Font.GothamBold
farmArrow.Parent = farmDropdownBtn

local farmOptionsList = Instance.new("Frame")
farmOptionsList.Size = UDim2.new(1, -20, 0, 145)
farmOptionsList.Position = UDim2.new(0, 10, 0, 44)
farmOptionsList.BackgroundTransparency = 1
farmOptionsList.Parent = farmDropdownCard

local farmListLayout = Instance.new("UIListLayout")
farmListLayout.Parent = farmOptionsList
farmListLayout.SortOrder = Enum.SortOrder.LayoutOrder
farmListLayout.Padding = UDim.new(0, 6)

local isFarmDropdownOpen = false
farmDropdownBtn.MouseButton1Click:Connect(function()
    isFarmDropdownOpen = not isFarmDropdownOpen
    farmArrow.Text = isFarmDropdownOpen and "▲" or "▼"
    farmDropdownCard.Size = isFarmDropdownOpen and UDim2.new(1, 0, 0, 195) or UDim2.new(1, 0, 0, 44)
end)

local farmOptionBtns = {}
for index, targetName in ipairs({"Auto Level", "Cake Prince", "Bones", "Nearby Mobs"}) do
    local optBtn = Instance.new("TextButton")
    optBtn.Size = UDim2.new(1, 0, 0, 30)
    optBtn.Text = "   " .. targetName
    optBtn.TextXAlignment = Enum.TextXAlignment.Left
    optBtn.Font = Enum.Font.GothamBold
    optBtn.TextSize = 12
    optBtn.LayoutOrder = index
    optBtn.Parent = farmOptionsList
    addCorner(optBtn, 6)

    if targetName == selectedFarmTarget then
        optBtn.BackgroundColor3 = BANANA_YELLOW
        optBtn.TextColor3 = BANANA_TEXT_ON
    else
        optBtn.BackgroundColor3 = Color3.fromRGB(18, 18, 22)
        optBtn.TextColor3 = Color3.fromRGB(150, 150, 160)
    end

    optBtn.MouseButton1Click:Connect(function()
        selectedFarmTarget = targetName
        farmDropdownLabel.Text = "Target: " .. selectedFarmTarget
        isFarmDropdownOpen = false
        farmArrow.Text = "▼"
        farmDropdownCard.Size = UDim2.new(1, 0, 0, 44)

        for name, btn in pairs(farmOptionBtns) do
            if name == selectedFarmTarget then
                btn.BackgroundColor3 = BANANA_YELLOW
                btn.TextColor3 = BANANA_TEXT_ON
            else
                btn.BackgroundColor3 = Color3.fromRGB(18, 18, 22)
                btn.TextColor3 = Color3.fromRGB(150, 150, 160)
            end
        end
    end)
    farmOptionBtns[targetName] = optBtn
end

-- DISTANCE FARM NEARBY MOBS SLIDER (ngay dưới ô chọn chế độ farm)
;(function()
    local MIN_R, MAX_R = 50, 1000
    local startR = math.clamp(tonumber(_G.NearbyMobRadius) or 400, MIN_R, MAX_R)
    _G.NearbyMobRadius = startR

    local card = Instance.new("Frame")
    card.Name = "NearbyMobDistanceCard"
    card.Size = UDim2.new(1, 0, 0, 56)
    card.BackgroundColor3 = BANANA_CARD
    card.LayoutOrder = 12
    card.Parent = farmPage
    addCorner(card, 8)
    addStroke(card, BANANA_CARD_BORDER, 1.2)

    local title = Instance.new("TextLabel")
    title.Size = UDim2.new(0.65, 0, 0, 28)
    title.Position = UDim2.new(0, 12, 0, 4)
    title.BackgroundTransparency = 1
    title.Text = "Distance Farm Nearby Mobs"
    title.TextColor3 = Color3.fromRGB(255, 255, 255)
    title.TextSize = 12
    title.Font = Enum.Font.GothamBold
    title.TextXAlignment = Enum.TextXAlignment.Left
    title.Parent = card

    local box = Instance.new("TextBox")
    box.Size = UDim2.new(0, 60, 0, 24)
    box.Position = UDim2.new(1, -70, 0, 6)
    box.BackgroundColor3 = Color3.fromRGB(18, 18, 22)
    box.TextColor3 = Color3.fromRGB(255, 255, 255)
    box.TextSize = 12
    box.Font = Enum.Font.GothamBold
    box.Text = tostring(startR)
    box.ClearTextOnFocus = false
    box.Parent = card
    addCorner(box, 6)

    local track = Instance.new("TextButton")
    track.Size = UDim2.new(1, -24, 0, 8)
    track.Position = UDim2.new(0, 12, 1, -14)
    track.BackgroundColor3 = Color3.fromRGB(18, 18, 22)
    track.BorderSizePixel = 0
    track.Text = ""
    track.AutoButtonColor = false
    track.Parent = card
    addCorner(track, 4)

    local fill = Instance.new("Frame")
    fill.Size = UDim2.new((startR - MIN_R) / (MAX_R - MIN_R), 0, 1, 0)
    fill.BackgroundColor3 = BANANA_YELLOW
    fill.BorderSizePixel = 0
    fill.Parent = track
    addCorner(fill, 4)

    local function setRadius(v)
        v = math.clamp(math.floor(v), MIN_R, MAX_R)
        _G.NearbyMobRadius = v
        box.Text = tostring(v)
        fill.Size = UDim2.new((v - MIN_R) / (MAX_R - MIN_R), 0, 1, 0)
    end

    local dragging = false
    local function fromX(x)
        local w = track.AbsoluteSize.X
        if w <= 0 then return end
        local rel = math.clamp((x - track.AbsolutePosition.X) / w, 0, 1)
        setRadius(MIN_R + rel * (MAX_R - MIN_R))
    end

    track.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            dragging = true
            fromX(input.Position.X)
        end
    end)
    UserInputService.InputChanged:Connect(function(input)
        if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
            fromX(input.Position.X)
        end
    end)
    UserInputService.InputEnded:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            dragging = false
        end
    end)
    box.FocusLost:Connect(function()
        local n = tonumber(box.Text)
        if n then setRadius(n) else box.Text = tostring(_G.NearbyMobRadius) end
    end)
end)()

createToggleFeature(farmPage, "AutoFarmTargetToggle", "Auto Farm", "Automatically farm the selected target", 13, autoFarmEnabled, function(state)
    autoFarmEnabled = state
    if not state and selectedFarmTarget == "Bones" and Q.BonesFarm then
        Q.BonesFarm.setStatus("Disabled")
    end
    if not state then
        -- Tắt Auto Farm (Level / Bones / Cake Prince...): dừng NGAY mọi chuyến bay và mục tiêu đang dở,
        -- không để script bay nốt tới đảo.
        targetEnemy = nil
        Q.flyingToGate = false
        Q.flyingToExit = false
        stopAllFlying()
    end
    if state then
        if toggleUpdateFuncs["AutoFarmMaterialToggle"] then toggleUpdateFuncs["AutoFarmMaterialToggle"](false) end
        if toggleUpdateFuncs["AutoFarmBossToggle"] then toggleUpdateFuncs["AutoFarmBossToggle"](false) end
        -- FIX: toggleUpdateFuncs chỉ đổi hình ô tick, phải tự tắt biến thật để không chạy chồng chéo.
        autoFarmMaterialEnabled = false
    end
end)

createToggleFeature(farmPage, "AutoQuestToggle", "Auto Quest", "Automatically accept level-appropriate quests (including Haunted Castle)", 14, autoQuestEnabled, function(state)
    autoQuestEnabled = state
end)

-- UI & COMPONENT CHỨC NĂNG AUTO FARM MATERIAL
local materialDropdownCard = Instance.new("Frame")
materialDropdownCard.Size = UDim2.new(1, 0, 0, 44)
materialDropdownCard.BackgroundColor3 = BANANA_CARD
materialDropdownCard.LayoutOrder = 21
materialDropdownCard.ClipsDescendants = true
materialDropdownCard.Parent = farmPage
addCorner(materialDropdownCard, 8)
addStroke(materialDropdownCard, BANANA_CARD_BORDER, 1.2)

local materialDropdownBtn = Instance.new("TextButton")
materialDropdownBtn.Size = UDim2.new(1, 0, 0, 44)
materialDropdownBtn.BackgroundTransparency = 1
materialDropdownBtn.Text = ""
materialDropdownBtn.Parent = materialDropdownCard

local materialDropdownLabel = Instance.new("TextLabel")
materialDropdownLabel.Size = UDim2.new(1, -45, 1, 0)
materialDropdownLabel.Position = UDim2.new(0, 12, 0, 0)
materialDropdownLabel.BackgroundTransparency = 1
materialDropdownLabel.Text = "📦 Material (Sea " .. tostring(currentSeaIndex) .. "): " .. selectedMaterialTarget
materialDropdownLabel.TextColor3 = Color3.fromRGB(255, 255, 255)
materialDropdownLabel.TextSize = 12
materialDropdownLabel.Font = Enum.Font.GothamBold
materialDropdownLabel.TextXAlignment = Enum.TextXAlignment.Left
materialDropdownLabel.Parent = materialDropdownBtn

local materialArrow = Instance.new("TextLabel")
materialArrow.Size = UDim2.new(0, 35, 1, 0)
materialArrow.Position = UDim2.new(1, -35, 0, 0)
materialArrow.BackgroundTransparency = 1
materialArrow.Text = "▼"
materialArrow.TextColor3 = BANANA_YELLOW
materialArrow.TextSize = 12
materialArrow.Font = Enum.Font.GothamBold
materialArrow.Parent = materialDropdownBtn

local materialOptionsList = Instance.new("ScrollingFrame")
materialOptionsList.Size = UDim2.new(1, -20, 0, 140)
materialOptionsList.Position = UDim2.new(0, 10, 0, 44)
materialOptionsList.BackgroundTransparency = 1
materialOptionsList.BorderSizePixel = 0
materialOptionsList.ScrollBarThickness = 3
materialOptionsList.ScrollBarImageColor3 = BANANA_YELLOW
materialOptionsList.Parent = materialDropdownCard

local materialListLayout = Instance.new("UIListLayout")
materialListLayout.Parent = materialOptionsList
materialListLayout.SortOrder = Enum.SortOrder.LayoutOrder
materialListLayout.Padding = UDim.new(0, 6)

local isMaterialDropdownOpen = false
materialDropdownBtn.MouseButton1Click:Connect(function()
    isMaterialDropdownOpen = not isMaterialDropdownOpen
    materialArrow.Text = isMaterialDropdownOpen and "▲" or "▼"
    materialDropdownCard.Size = isMaterialDropdownOpen and UDim2.new(1, 0, 0, 195) or UDim2.new(1, 0, 0, 44)
end)

local materialOptionBtns = {}
local materialListNames = {
    "Scrap Metal & Leather", 
    "Angel Wing", 
    "Fish Tail", 
    "Magma Ore", 
    "Vampire Fang", 
    "Ectoplasm",
    "Radioactive Material", 
    "Mystic Droplet", 
    "Dragon Scale", 
    "Conjured Cocoa", 
    "Mini Tusk", 
    "Demonic Soul"
}

-- Chỉ hiện nguyên liệu có thể farm ở Sea đang đứng (Sea 1 / 2 / 3)
do
    local filtered = {}
    for _, name in ipairs(materialListNames) do
        local d = materialData[name]
        if d and d[currentSeaIndex] then filtered[#filtered + 1] = name end
    end
    materialListNames = filtered
    local valid = false
    for _, name in ipairs(materialListNames) do
        if name == selectedMaterialTarget then valid = true break end
    end
    if not valid then selectedMaterialTarget = materialListNames[1] or "" end
    materialDropdownLabel.Text = "📦 Material (Sea " .. tostring(currentSeaIndex) .. "): " .. selectedMaterialTarget
end

for index, matName in ipairs(materialListNames) do
    local optBtn = Instance.new("TextButton")
    optBtn.Size = UDim2.new(1, -6, 0, 30)
    optBtn.Text = "   " .. matName
    optBtn.TextXAlignment = Enum.TextXAlignment.Left
    optBtn.Font = Enum.Font.GothamBold
    optBtn.TextSize = 12
    optBtn.LayoutOrder = index
    optBtn.Parent = materialOptionsList
    addCorner(optBtn, 6)

    if matName == selectedMaterialTarget then
        optBtn.BackgroundColor3 = BANANA_YELLOW
        optBtn.TextColor3 = BANANA_TEXT_ON
    else
        optBtn.BackgroundColor3 = Color3.fromRGB(18, 18, 22)
        optBtn.TextColor3 = Color3.fromRGB(150, 150, 160)
    end

    optBtn.MouseButton1Click:Connect(function()
        selectedMaterialTarget = matName
        currentMatPointIndex = 1
        materialDropdownLabel.Text = "📦 Material (Sea " .. tostring(currentSeaIndex) .. "): " .. selectedMaterialTarget
        isMaterialDropdownOpen = false
        materialArrow.Text = "▼"
        materialDropdownCard.Size = UDim2.new(1, 0, 0, 44)

        for name, btn in pairs(materialOptionBtns) do
            if name == selectedMaterialTarget then
                btn.BackgroundColor3 = BANANA_YELLOW
                btn.TextColor3 = BANANA_TEXT_ON
            else
                btn.BackgroundColor3 = Color3.fromRGB(18, 18, 22)
                btn.TextColor3 = Color3.fromRGB(150, 150, 160)
            end
        end
    end)
    materialOptionBtns[matName] = optBtn
end
materialOptionsList.CanvasSize = UDim2.new(0, 0, 0, #materialListNames * 36)

createToggleFeature(farmPage, "AutoFarmMaterialToggle", "Auto Farm Material", "Fly to and defeat mobs that drop the selected material", 22, autoFarmMaterialEnabled, function(state)
    autoFarmMaterialEnabled = state
    if state then
        currentMatPointIndex = 1
        if toggleUpdateFuncs["AutoFarmTargetToggle"] then toggleUpdateFuncs["AutoFarmTargetToggle"](false) end
        if toggleUpdateFuncs["AutoFarmBossToggle"] then toggleUpdateFuncs["AutoFarmBossToggle"](false) end
        autoFarmEnabled = false
    end
end)

-- TAB BOSS CONTENT
local bossDropdownCard = Instance.new("Frame")
bossDropdownCard.Size = UDim2.new(1, 0, 0, 44)
bossDropdownCard.BackgroundColor3 = BANANA_CARD
bossDropdownCard.LayoutOrder = 1
bossDropdownCard.ClipsDescendants = true
bossDropdownCard.Parent = bossPage
addCorner(bossDropdownCard, 8)
addStroke(bossDropdownCard, BANANA_CARD_BORDER, 1.2)

local bossDropdownBtn = Instance.new("TextButton")
bossDropdownBtn.Size = UDim2.new(1, 0, 0, 44)
bossDropdownBtn.BackgroundTransparency = 1
bossDropdownBtn.Text = ""
bossDropdownBtn.Parent = bossDropdownCard

local bossDropdownLabel = Instance.new("TextLabel")
bossDropdownLabel.Size = UDim2.new(1, -45, 1, 0)
bossDropdownLabel.Position = UDim2.new(0, 12, 0, 0)
bossDropdownLabel.BackgroundTransparency = 1
bossDropdownLabel.Text = "👑 Boss: " .. selectedBossTarget
bossDropdownLabel.TextColor3 = Color3.fromRGB(255, 215, 0)
bossDropdownLabel.TextSize = 12
bossDropdownLabel.Font = Enum.Font.GothamBold
bossDropdownLabel.TextXAlignment = Enum.TextXAlignment.Left
bossDropdownLabel.Parent = bossDropdownBtn

local bossArrow = Instance.new("TextLabel")
bossArrow.Size = UDim2.new(0, 35, 1, 0)
bossArrow.Position = UDim2.new(1, -35, 0, 0)
bossArrow.BackgroundTransparency = 1
bossArrow.Text = "▼"
bossArrow.TextColor3 = BANANA_YELLOW
bossArrow.TextSize = 12
bossArrow.Font = Enum.Font.GothamBold
bossArrow.Parent = bossDropdownBtn

local bossListScroll = Instance.new("ScrollingFrame")
bossListScroll.Size = UDim2.new(1, -20, 0, 180)
bossListScroll.Position = UDim2.new(0, 10, 0, 44)
bossListScroll.BackgroundTransparency = 1
bossListScroll.BorderSizePixel = 0
bossListScroll.ScrollBarThickness = 3
bossListScroll.ScrollBarImageColor3 = BANANA_YELLOW
bossListScroll.Parent = bossDropdownCard

local bossListLayout = Instance.new("UIListLayout")
bossListLayout.Parent = bossListScroll
bossListLayout.SortOrder = Enum.SortOrder.LayoutOrder
bossListLayout.Padding = UDim.new(0, 5)

local isBossDropdownOpen = false
bossDropdownBtn.MouseButton1Click:Connect(function()
    isBossDropdownOpen = not isBossDropdownOpen
    bossArrow.Text = isBossDropdownOpen and "▲" or "▼"
    bossDropdownCard.Size = isBossDropdownOpen and UDim2.new(1, 0, 0, 230) or UDim2.new(1, 0, 0, 44)
end)

local bossBtns = {}
local function renderBossList()
    for _, child in pairs(bossListScroll:GetChildren()) do
        if child:IsA("TextButton") or child:IsA("TextLabel") then child:Destroy() end
    end
    bossBtns = {}
    local currentLayoutOrder = 1
    do
        local seaName, bosses = "Sea " .. currentSeaIndex, (seaBosses[currentSeaIndex] or {})
        local seaLabel = Instance.new("TextLabel")
        seaLabel.Size = UDim2.new(1, 0, 0, 22)
        seaLabel.BackgroundTransparency = 1
        seaLabel.Text = "  📌 " .. seaName
        seaLabel.TextColor3 = BANANA_YELLOW
        seaLabel.Font = Enum.Font.GothamBold
        seaLabel.TextSize = 11
        seaLabel.TextXAlignment = Enum.TextXAlignment.Left
        seaLabel.LayoutOrder = currentLayoutOrder
        seaLabel.Parent = bossListScroll
        currentLayoutOrder = currentLayoutOrder + 1

        for _, bName in ipairs(bosses) do
            local bBtn = Instance.new("TextButton")
            bBtn.Size = UDim2.new(1, -6, 0, 28)
            bBtn.Text = "     " .. bName
            bBtn.TextXAlignment = Enum.TextXAlignment.Left
            bBtn.Font = Enum.Font.Gotham
            bBtn.TextSize = 11
            bBtn.LayoutOrder = currentLayoutOrder
            bBtn.Parent = bossListScroll
            currentLayoutOrder = currentLayoutOrder + 1
            addCorner(bBtn, 6)

            if bName == selectedBossTarget then
                bBtn.BackgroundColor3 = BANANA_YELLOW
                bBtn.TextColor3 = BANANA_TEXT_ON
            else
                bBtn.BackgroundColor3 = Color3.fromRGB(18, 18, 22)
                bBtn.TextColor3 = Color3.fromRGB(160, 160, 170)
            end

            bBtn.MouseButton1Click:Connect(function()
                selectedBossTarget = bName
                bossDropdownLabel.Text = "👑 Boss: " .. selectedBossTarget
                isBossDropdownOpen = false
                bossArrow.Text = "▼"
                bossDropdownCard.Size = UDim2.new(1, 0, 0, 44)

                for name, btn in pairs(bossBtns) do
                    if name == selectedBossTarget then
                        btn.BackgroundColor3 = BANANA_YELLOW
                        btn.TextColor3 = BANANA_TEXT_ON
                    else
                        btn.BackgroundColor3 = Color3.fromRGB(18, 18, 22)
                        btn.TextColor3 = Color3.fromRGB(160, 160, 170)
                    end
                end
            end)
            bossBtns[bName] = bBtn
        end
    end
    bossListScroll.CanvasSize = UDim2.new(0, 0, 0, currentLayoutOrder * 32)
end
renderBossList()

createToggleFeature(bossPage, "AutoFarmBossToggle", "Auto Farm Boss", "Automatically travel to and defeat the selected Boss", 2, false, function(state)
    if state then
        if selectedFarmTarget ~= "Farm Boss" then Q.prevFarmTarget = selectedFarmTarget end
        selectedFarmTarget = "Farm Boss"
        if toggleUpdateFuncs["AutoFarmTargetToggle"] then toggleUpdateFuncs["AutoFarmTargetToggle"](false) end
        if toggleUpdateFuncs["AutoFarmMaterialToggle"] then toggleUpdateFuncs["AutoFarmMaterialToggle"](false) end
        autoFarmMaterialEnabled = false
        autoFarmEnabled = true
    else
        autoFarmEnabled = false
        -- Trả lại mục tiêu Auto Farm trước đó để toggle Auto Farm thường không bị kẹt ở "Farm Boss".
        if selectedFarmTarget == "Farm Boss" and Q.prevFarmTarget then
            selectedFarmTarget = Q.prevFarmTarget
        end
    end
end)

-- Đã bỏ các thẻ trạng thái trong TAB Boss theo yêu cầu.

createToggleFeature(bossPage, "AutoEliteHunterToggle", "Auto Elite Hunter", "Automatically accept Elite quests and defeat Diablo / Urban / Deandre (Sea 3)", 5, false, function(state)
    if state then
        if not World3 then
            EH.status = "Elite Hunter chỉ có ở Sea 3"
        end
        if toggleUpdateFuncs["AutoFarmTargetToggle"] then toggleUpdateFuncs["AutoFarmTargetToggle"](false) end
        if toggleUpdateFuncs["AutoFarmMaterialToggle"] then toggleUpdateFuncs["AutoFarmMaterialToggle"](false) end
        if toggleUpdateFuncs["AutoFarmBossToggle"] then toggleUpdateFuncs["AutoFarmBossToggle"](false) end
        autoFarmEnabled = false
        autoFarmMaterialEnabled = false
        _G.EliteHunter = true
    else
        _G.EliteHunter = false
        _G.EliteBusy = false
        EH.status = "Disabled"
        targetEnemy = nil
        stopAllFlying()
    end
end)

-- [MỚI] Tab Boss: công tắc cho logic Tyrant of the Skies (Sea 3) vốn đã có sẵn nhưng chưa có nút bật/tắt.
function TY.exclusive()
    for _, id in ipairs({"AutoFarmTargetToggle", "AutoFarmMaterialToggle", "AutoFarmBossToggle", "AutoEliteHunterToggle"}) do
        if toggleUpdateFuncs[id] then pcall(toggleUpdateFuncs[id], false) end
    end
    autoFarmEnabled = false
    autoFarmMaterialEnabled = false
    _G.EliteHunter = false
    _G.EliteBusy = false
end

if World3 then
    createToggleFeature(bossPage, "AutoTyrantFarmToggle", "Auto Farm Tyrant of the Skies", "Farm Tiki Outpost mobs to light the 4 eyes, then smash the vases and defeat the boss (Sea 3)", 6, false, function(state)
        if state then
            TY.exclusive()
            TY.phase = "farm"; TY.kills = 0; TY.sideKills = 0; TY.vaseTry = {}
            _G.TyrantFarm = true
            _G.TyrantSummon = false
            if toggleUpdateFuncs["AutoTyrantSummonToggle"] then pcall(toggleUpdateFuncs["AutoTyrantSummonToggle"], false) end
        else
            _G.TyrantFarm = false
            TY.status = "Disabled"
            TY.hover = nil; TY.goal = nil; TY.hold = nil
            targetEnemy = nil
            if not _G.TyrantSummon then stopAllFlying() end
        end
    end)

    createToggleFeature(bossPage, "AutoTyrantSummonToggle", "Auto Summon Tyrant", "Skip farming: only smash the clay vases and fight Tyrant (use when the 4 eyes are already lit)", 7, false, function(state)
        if state then
            TY.exclusive()
            TY.phase = "summon"; TY.phaseAt = tick(); TY.vaseTry = {}; TY.vaseAt = 0
            _G.TyrantSummon = true
            _G.TyrantFarm = false
            if toggleUpdateFuncs["AutoTyrantFarmToggle"] then pcall(toggleUpdateFuncs["AutoTyrantFarmToggle"], false) end
        else
            _G.TyrantSummon = false
            TY.status = "Disabled"
            TY.hover = nil; TY.goal = nil; TY.hold = nil
            targetEnemy = nil
            if not _G.TyrantFarm then stopAllFlying() end
        end
    end)
end


-- BỘ ĐIỀU PHỐI TÁC VỤ THÔNG MINH (SMART TASK CONTROLLER)
-- Chỉ cho tác vụ ưu tiên cao hơn chiếm quyền điều khiển ở mỗi lượt.
-- Các tính năng được bật nhưng phải nhường sẽ giữ trạng thái ON và tự tiếp tục
-- khi tác vụ ưu tiên cao hơn kết thúc; không tự tắt toggle chỉ vì đang phải chờ.
-- Thứ tự: mua võ > nhặt trái > Pirate Raid > Elite/Tyrant/Dough
--         > nguyên liệu > Auto Level/Boss > Chest.
-- =========================================================
Q.SmartController = Q.SmartController or {}
Q.SmartController.priorities = {
    melee = 100,
    fruit = 80,
    pirate = 75,
    racev2 = 66,
    elite = 64,
    tyrant = 63,
    material = 52,
    farm = 50,
    chest = 10,
}
Q.SmartController.labels = {
    melee = "Mua Fighting Style",
    fruit = "Nhặt hoặc xử lý trái",
    pirate = "Pirate Raid",
    racev2 = "Nâng Race V2",
    elite = "Elite Hunter",
    tyrant = "Tyrant of the Skies",
    material = "Farm nguyên liệu",
    farm = "Auto Level / Boss",
    chest = "Auto Farm Chest",
}

-- Resolve theo thứ tự ưu tiên giảm dần để tránh cấp phát bảng mỗi 0,05 giây.
-- Dough King dùng các tác vụ con có sẵn (farm Material/Cake/Elite), vì vậy chỉ
-- điều phối tác vụ con đang thực sự chạy; không để bộ Dough King chặn chính nó.
function Q.SmartController.resolveSmartTask()
    local name = nil
    if _G.BuyMeleeActive == true or (Q.MeleeShop and Q.MeleeShop.running == true) then
        name = "melee"
    elseif _G.FruitPickupBusy == true then
        name = "fruit"
    elseif _G.PirateRaidBusy == true then
        name = "pirate"
    elseif _G.RaceV2Busy == true then
        name = "racev2"
    elseif _G.EliteBusy == true then
        name = "elite"
    elseif _G.TyrantFarm == true or _G.TyrantSummon == true then
        name = "tyrant"
    elseif autoFarmMaterialEnabled == true then
        name = "material"
    elseif autoFarmEnabled == true then
        name = "farm"
    elseif autoChestEnabled == true then
        name = "chest"
    end

    Q.SmartController.activeTask = name
    Q.SmartController.activeLabel = name and Q.SmartController.labels[name] or "Đang chờ"
    _G.MinhHubActiveTask = name or "idle"
    _G.MinhHubActiveTaskLabel = Q.SmartController.activeLabel
    return name
end

function Q.SmartController.getActiveTask()
    return Q.SmartController.resolveSmartTask()
end

function Q.SmartController.getStatus()
    Q.SmartController.resolveSmartTask()
    return Q.SmartController.activeLabel
end

function Q.SmartController.canRun(taskName)
    taskName = tostring(taskName or "")
    local priorities = Q.SmartController.priorities
    local taskPriority = priorities[taskName]
    if not taskPriority then return false end
    local activeTask = Q.SmartController.resolveSmartTask()
    if not activeTask or activeTask == taskName then return true end
    return taskPriority > (priorities[activeTask] or 0)
end

-- AUTO FARM CHEST (tab Farm)
createToggleFeature(farmPage, "AutoFarmChestToggle", "Auto Farm Chest", "Collect chests when higher-priority tasks are idle; resume after farming finishes", 31, autoChestEnabled, function(state)
    autoChestEnabled = state
    -- Không tự tắt/tắt hộ các farm khác. Bộ điều phối sẽ nhường quyền di chuyển.
    -- Khi tắt, điều kiện keepGoing của chuyến bay rương sẽ tự hủy chuyến đó.
end)

-- TAB GACHA CONTENT
createToggleFeature(gachaPage, "AutoRandomBonesToggle", "Auto Random Bones", "Automatically spend 50 Bones for a random reward from Death King", 1, autoRandomBonesEnabled, function(state)
    autoRandomBonesEnabled = state
end)

createToggleFeature(gachaPage, "AutoStoreFruitToggle", "Auto Store Fruit", "Automatically store all Devil Fruits from the Backpack in storage", 3, autoStoreFruitEnabled, function(state)
    autoStoreFruitEnabled = state
end)

createToggleFeature(gachaPage, "AutoPickupFruitToggle", "Auto Collect Fruit", "Prioritize fruit collection over regular farming; pause farming and then resume", 5, _G.AutoPickupFruit, function(state)
    _G.AutoPickupFruit = state
    if not state then
        -- Chỉ dừng chuyến bay của tính năng này khi nó còn quyền điều khiển;
        -- không hủy nhầm tween của tác vụ ưu tiên cao hơn.
        local ownsControl = Q.SmartController.canRun("fruit")
        _G.FruitPickupBusy = false
        if ownsControl then stopAllFlying() end
    end
end)

createToggleFeature(gachaPage, "NaturalFruitOnlyToggle", "Only Teleport Natural Fruit", "Auto Collect Fruit only flies to fruits that spawned naturally on the map (skips fruits dropped by players)", 6, false, function(state)
    _G.NaturalFruitOnly = state
end)

createToggleFeature(gachaPage, "DropFruitWhenFullToggle", "Drop Fruit at Position When Full", "When fruit storage is full, fly to the saved drop position and drop the fruit there (set the position with the button below)", 7, false, function(state)
    _G.DropFruitWhenFull = state
end)

;(function()
    local card = Instance.new("Frame")
    card.Size = UDim2.new(1, 0, 0, 38)
    card.BackgroundColor3 = BANANA_CARD
    card.LayoutOrder = 8
    card.Parent = gachaPage
    addCorner(card, 6)
    local lbl = Instance.new("TextLabel")
    lbl.Size = UDim2.new(0.6, 0, 1, 0)
    lbl.Position = UDim2.new(0, 12, 0, 0)
    lbl.BackgroundTransparency = 1
    lbl.Text = "Drop position: not set"
    lbl.TextColor3 = Color3.fromRGB(255, 255, 255)
    lbl.TextSize = 12
    lbl.Font = Enum.Font.GothamMedium
    lbl.TextXAlignment = Enum.TextXAlignment.Left
    lbl.Parent = card
    local btn = Instance.new("TextButton")
    btn.Size = UDim2.new(0, 120, 0, 26)
    btn.Position = UDim2.new(1, -130, 0.5, -13)
    btn.BackgroundColor3 = BANANA_YELLOW
    btn.TextColor3 = BANANA_TEXT_ON
    btn.TextSize = 12
    btn.Font = Enum.Font.GothamBold
    btn.Text = "Set Here"
    btn.AutoButtonColor = true
    btn.Parent = card
    addCorner(btn, 6)
    btn.MouseButton1Click:Connect(function()
        local c = LocalPlayer.Character
        local r = c and c:FindFirstChild("HumanoidRootPart")
        if r then
            _G.DropFruitPos = r.Position
            lbl.Text = string.format("Drop position: %d, %d, %d", r.Position.X, r.Position.Y, r.Position.Z)
        end
    end)
end)()

createToggleFeature(gachaPage, "AutoRandomFruitToggle", "Auto Buy Random Fruit", "Try purchasing remotely; if rejected, fly to Zioles and buy. Limited to once every 2 hours; Lv. 50+ required. Use with Auto Store Fruit", 4, autoRandomFruitEnabled, function(state)
    autoRandomFruitEnabled = state
    if not state then _G.FruitPickupBusy = false end
end)

-- Thẻ trạng thái Random/Store trên tab Gacha (IIFE để không tăng số local của chunk chính)
;(function()
    local card = Instance.new("Frame")
    card.Size = UDim2.new(1, 0, 0, 62)
    card.BackgroundColor3 = BANANA_CARD
    card.LayoutOrder = 10
    card.Parent = gachaPage
    addCorner(card, 8)
    addStroke(card, BANANA_CARD_BORDER, 1)

    local txt = Instance.new("TextLabel")
    txt.Size = UDim2.new(1, -24, 1, -8)
    txt.Position = UDim2.new(0, 12, 0, 4)
    txt.BackgroundTransparency = 1
    txt.TextColor3 = Color3.fromRGB(190, 190, 200)
    txt.TextSize = 11
    txt.Font = Enum.Font.Gotham
    txt.TextWrapped = true
    txt.TextXAlignment = Enum.TextXAlignment.Left
    txt.TextYAlignment = Enum.TextYAlignment.Top
    txt.Parent = card

    _G.MHSpawn(function()
        while txt.Parent do
            txt.Text = "🎲 Random: " .. tostring(_G.RandomFruitStatus or "-")
                .. "\n📦 Store: " .. tostring(_G.StoreFruitStatus or "-")
            task.wait(0.5)
        end
    end)
end)()

-- KHUNG HIỂN THỊ DANH SÁCH TRÁI ÁC QUỶ ĐANG BÁN TRONG SHOP
local stockFrame = Instance.new("Frame")
stockFrame.Size = UDim2.new(1, 0, 0, 230)
stockFrame.BackgroundColor3 = BANANA_CARD
stockFrame.LayoutOrder = 1
stockFrame.Parent = shopPage
addCorner(stockFrame, 8)
addStroke(stockFrame, BANANA_CARD_BORDER, 1.2)

local stockTitle = Instance.new("TextLabel")
stockTitle.Size = UDim2.new(1, -200, 0, 30)
stockTitle.Position = UDim2.new(0, 12, 0, 4)
stockTitle.BackgroundTransparency = 1
stockTitle.Text = "🍎 Stock: Regular Shop"
stockTitle.TextColor3 = Color3.fromRGB(255, 215, 0)
stockTitle.TextSize = 12
stockTitle.Font = Enum.Font.GothamBold
stockTitle.TextXAlignment = Enum.TextXAlignment.Left
stockTitle.Parent = stockFrame


local btnNormalStock = Instance.new("TextButton")
btnNormalStock.Size = UDim2.new(0, 85, 0, 24)
btnNormalStock.Position = UDim2.new(1, -180, 0, 6)
btnNormalStock.BackgroundColor3 = BANANA_YELLOW
btnNormalStock.Text = "🍎 Regular Shop"
btnNormalStock.TextColor3 = BANANA_TEXT_ON
btnNormalStock.Font = Enum.Font.GothamBold
btnNormalStock.TextSize = 10
btnNormalStock.Parent = stockFrame
addCorner(btnNormalStock, 6)

local btnMirageStock = Instance.new("TextButton")
btnMirageStock.Size = UDim2.new(0, 90, 0, 24)
btnMirageStock.Position = UDim2.new(1, -90, 0, 6)
btnMirageStock.BackgroundColor3 = Color3.fromRGB(35, 35, 45)
btnMirageStock.Text = "🏝 Mirage Island"
btnMirageStock.TextColor3 = Color3.fromRGB(200, 200, 200)
btnMirageStock.Font = Enum.Font.GothamBold
btnMirageStock.TextSize = 10
btnMirageStock.Parent = stockFrame
addCorner(btnMirageStock, 6)

local stockScroll = Instance.new("ScrollingFrame")
stockScroll.Size = UDim2.new(1, -20, 0, 180)
stockScroll.Position = UDim2.new(0, 10, 0, 38)
stockScroll.BackgroundTransparency = 1
stockScroll.BorderSizePixel = 0
stockScroll.ScrollBarThickness = 3
stockScroll.ScrollBarImageColor3 = BANANA_YELLOW
stockScroll.Parent = stockFrame

local stockListLayout = Instance.new("UIListLayout")
stockListLayout.Parent = stockScroll
stockListLayout.SortOrder = Enum.SortOrder.LayoutOrder
stockListLayout.Padding = UDim.new(0, 4)

local function updateFruitStock(isMirage)
    currentShopMode = isMirage
    if isMirage then
        stockTitle.Text = "🏝️ Stock: Mirage Island"
        btnMirageStock.BackgroundColor3 = BANANA_YELLOW
        btnMirageStock.TextColor3 = BANANA_TEXT_ON
        btnNormalStock.BackgroundColor3 = Color3.fromRGB(35, 35, 45)
        btnNormalStock.TextColor3 = Color3.fromRGB(200, 200, 200)
    else
        stockTitle.Text = "🍎 Stock: Regular Shop"
        btnNormalStock.BackgroundColor3 = BANANA_YELLOW
        btnNormalStock.TextColor3 = BANANA_TEXT_ON
        btnMirageStock.BackgroundColor3 = Color3.fromRGB(35, 35, 45)
        btnMirageStock.TextColor3 = Color3.fromRGB(200, 200, 200)
    end

    for _, child in pairs(stockScroll:GetChildren()) do
        if child:IsA("Frame") or child:IsA("TextLabel") then 
            child:Destroy() 
        end
    end

    pcall(function()
        local commF = ReplicatedStorage:FindFirstChild("Remotes") and ReplicatedStorage.Remotes:FindFirstChild("CommF_")
        if not commF then
            local err = Instance.new("TextLabel")
            err.Size = UDim2.new(1, 0, 0, 30)
            err.BackgroundTransparency = 1
            err.Text = "CommF_ remote not found"
            err.TextColor3 = Color3.fromRGB(200, 150, 150)
            err.Font = Enum.Font.Gotham
            err.TextSize = 11
            err.Parent = stockScroll
            return
        end

        local fruitsData = nil
        local attempts = {
            function() return isMirage and commF:InvokeServer("GetFruits", true) or commF:InvokeServer("GetFruits") end,
            function() return isMirage and commF:InvokeServer("GetFruits", true) or commF:InvokeServer("GetFruits", false) end,
            function() return commF:InvokeServer("GetFruitsShop") end,
        }
        -- Thử lại vài lần: server đôi khi trả nil/false lúc mới vào game.
        for round = 1, 3 do
            for _, fn in ipairs(attempts) do
                local ok, data = pcall(fn)
                if ok and type(data) == "table" and next(data) ~= nil then
                    fruitsData = data
                    break
                end
            end
            if fruitsData then break end
            task.wait(0.8)
        end

        -- Đọc cờ "đang bán" không phân biệt hoa/thường và kiểu dữ liệu (bool / số / chuỗi).
        local SALE_KEYS = {onsale = true, instock = true, stock = true, available = true}
        local function saleFlag(fruit)
            if type(fruit) ~= "table" then return nil end
            local found = nil
            for k, v in pairs(fruit) do
                if type(k) == "string" and SALE_KEYS[string.lower(k)] then
                    if v == true or v == 1 or v == "true" or v == "True" then return true end
                    if v == false or v == 0 or v == "false" or v == "False" then found = false end
                end
            end
            return found
        end

        local anyFlag = false
        if type(fruitsData) == "table" then
            for _, f in pairs(fruitsData) do
                if saleFlag(f) ~= nil then anyFlag = true break end
            end
        end

        local function fruitOnSale(fruit)
            if type(fruit) ~= "table" then return false end
            local flag = saleFlag(fruit)
            if flag ~= nil then return flag end
            -- không có cờ nào trong toàn bộ dữ liệu: coi mọi trái có giá là đang bán
            if anyFlag then return false end
            if fruit.Name or fruit.name then
                if fruit.Price ~= nil or fruit.price ~= nil or fruit.Cost ~= nil then return true end
            end
            return false
        end

        local function fruitName(fruit)
            return tostring(fruit.Name or fruit.name or fruit.Fruit or fruit.fruit or "Unknown")
        end

        local function fruitPrice(fruit)
            local p = fruit.Price or fruit.price or fruit.Cost or fruit.cost
            if type(p) == "number" then return "$" .. string.format("%d", p) end
            if p ~= nil then return tostring(p) end
            return "N/A"
        end

        if type(fruitsData) == "table" then
            local count = 0
            local listed = {}
            for key, fruit in pairs(fruitsData) do
                if type(fruit) ~= "table" then
                    if type(key) == "string" and type(fruit) == "boolean" and fruit then
                        fruit = { Name = key, OnSale = true }
                    else
                        fruit = nil
                    end
                elseif not (fruit.Name or fruit.name) and type(key) == "string" then
                    local tmp = {}
                    for k, v in pairs(fruit) do tmp[k] = v end
                    tmp.Name = key
                    fruit = tmp
                end
                if fruit and fruitOnSale(fruit) then
                    local nm = fruitName(fruit)
                    if not listed[nm] then
                        listed[nm] = true
                        count = count + 1
                        local itemFrame = Instance.new("Frame")
                        itemFrame.Size = UDim2.new(1, -6, 0, 28)
                        itemFrame.BackgroundColor3 = Color3.fromRGB(18, 18, 22)
                        itemFrame.LayoutOrder = count
                        itemFrame.Parent = stockScroll
                        addCorner(itemFrame, 5)

                        local nameLabel = Instance.new("TextLabel")
                        nameLabel.Size = UDim2.new(0.6, 0, 1, 0)
                        nameLabel.Position = UDim2.new(0, 8, 0, 0)
                        nameLabel.BackgroundTransparency = 1
                        nameLabel.Text = "• " .. nm
                        nameLabel.TextColor3 = Color3.fromRGB(255, 255, 255)
                        nameLabel.Font = Enum.Font.GothamBold
                        nameLabel.TextSize = 11
                        nameLabel.TextXAlignment = Enum.TextXAlignment.Left
                        nameLabel.Parent = itemFrame

                        local priceLabel = Instance.new("TextLabel")
                        priceLabel.Size = UDim2.new(0.4, -8, 1, 0)
                        priceLabel.Position = UDim2.new(0.6, 0, 0, 0)
                        priceLabel.BackgroundTransparency = 1
                        priceLabel.Text = fruitPrice(fruit)
                        priceLabel.TextColor3 = Color3.fromRGB(85, 255, 127)
                        priceLabel.Font = Enum.Font.GothamBold
                        priceLabel.TextSize = 11
                        priceLabel.TextXAlignment = Enum.TextXAlignment.Right
                        priceLabel.Parent = itemFrame
                    end
                end
            end
            
            if count == 0 then
                local emptyLabel = Instance.new("TextLabel")
                emptyLabel.Size = UDim2.new(1, 0, 0, 30)
                emptyLabel.BackgroundTransparency = 1
                local total = 0
                local sample = ""
                for k, v in pairs(fruitsData) do
                    total = total + 1
                    if total == 1 and type(v) == "table" then
                        local keys = {}
                        for kk in pairs(v) do keys[#keys + 1] = tostring(kk) end
                        sample = " | mẫu: " .. table.concat(keys, ",")
                    end
                end
                emptyLabel.TextWrapped = true
                emptyLabel.Size = UDim2.new(1, 0, 0, 44)
                emptyLabel.Text = (isMirage and "Mirage: no fruits on sale right now" or "Shop: no fruits on sale right now")
                    .. " (server trả " .. total .. " mục" .. sample .. ")"
                emptyLabel.TextColor3 = Color3.fromRGB(200, 150, 150)
                emptyLabel.Font = Enum.Font.Gotham
                emptyLabel.TextSize = 11
                emptyLabel.Parent = stockScroll
            end

            stockScroll.CanvasSize = UDim2.new(0, 0, 0, math.max(count, 1) * 32)
        else
            local emptyLabel = Instance.new("TextLabel")
            emptyLabel.Size = UDim2.new(1, 0, 0, 30)
            emptyLabel.BackgroundTransparency = 1
            emptyLabel.Text = "Unable to load fruit stock (server returned no table)"
            emptyLabel.TextColor3 = Color3.fromRGB(200, 150, 150)
            emptyLabel.Font = Enum.Font.Gotham
            emptyLabel.TextSize = 11
            emptyLabel.Parent = stockScroll
        end
    end)
end

btnNormalStock.MouseButton1Click:Connect(function()
    updateFruitStock(false)
end)

btnMirageStock.MouseButton1Click:Connect(function()
    updateFruitStock(true)
end)

shopPage:GetPropertyChangedSignal("Visible"):Connect(function()
    if shopPage.Visible then _G.MHSpawn(function() pcall(updateFruitStock, currentShopMode == true) end) end
end)

_G.MHSpawn(function()
    task.wait(1)
    updateFruitStock(false)
    -- Làm mới định kỳ (shop đổi trái mỗi 4 giờ; Mirage đổi theo đảo) để luôn hiện đúng kho đang bán.
    while task.wait(60) do
        if shopPage and shopPage.Visible then pcall(updateFruitStock, currentShopMode == true) end
    end
end)

-- TAB SETTINGS & CONFIG
local weaponDropdownCard = Instance.new("Frame")
weaponDropdownCard.Size = UDim2.new(1, 0, 0, 44)
weaponDropdownCard.BackgroundColor3 = BANANA_CARD
weaponDropdownCard.LayoutOrder = 1
weaponDropdownCard.ClipsDescendants = true
weaponDropdownCard.Parent = settingsPage
addCorner(weaponDropdownCard, 8)
addStroke(weaponDropdownCard, BANANA_CARD_BORDER, 1.2)

local weaponDropdownBtn = Instance.new("TextButton")
weaponDropdownBtn.Size = UDim2.new(1, 0, 0, 44)
weaponDropdownBtn.BackgroundTransparency = 1
weaponDropdownBtn.Text = ""
weaponDropdownBtn.Parent = weaponDropdownCard

local weaponDropdownLabel = Instance.new("TextLabel")
weaponDropdownLabel.Size = UDim2.new(1, -45, 1, 0)
weaponDropdownLabel.Position = UDim2.new(0, 12, 0, 0)
weaponDropdownLabel.BackgroundTransparency = 1
weaponDropdownLabel.Text = "Weapon: " .. selectedWeapon
weaponDropdownLabel.TextColor3 = Color3.fromRGB(255, 255, 255)
weaponDropdownLabel.TextSize = 12
weaponDropdownLabel.Font = Enum.Font.GothamBold
weaponDropdownLabel.TextXAlignment = Enum.TextXAlignment.Left
weaponDropdownLabel.Parent = weaponDropdownBtn

local weaponArrow = Instance.new("TextLabel")
weaponArrow.Size = UDim2.new(0, 35, 1, 0)
weaponArrow.Position = UDim2.new(1, -35, 0, 0)
weaponArrow.BackgroundTransparency = 1
weaponArrow.Text = "▼"
weaponArrow.TextColor3 = BANANA_YELLOW
weaponArrow.TextSize = 12
weaponArrow.Font = Enum.Font.GothamBold
weaponArrow.Parent = weaponDropdownBtn

local weaponOptionsList = Instance.new("Frame")
weaponOptionsList.Size = UDim2.new(1, -20, 0, 142)
weaponOptionsList.Position = UDim2.new(0, 10, 0, 44)
weaponOptionsList.BackgroundTransparency = 1
weaponOptionsList.Parent = weaponDropdownCard

local weaponListLayout = Instance.new("UIListLayout")
weaponListLayout.Parent = weaponOptionsList
weaponListLayout.SortOrder = Enum.SortOrder.LayoutOrder
weaponListLayout.Padding = UDim.new(0, 6)

local isWeaponDropdownOpen = false
weaponDropdownBtn.MouseButton1Click:Connect(function()
    isWeaponDropdownOpen = not isWeaponDropdownOpen
    weaponArrow.Text = isWeaponDropdownOpen and "▲" or "▼"
    weaponDropdownCard.Size = isWeaponDropdownOpen and UDim2.new(1, 0, 0, 195) or UDim2.new(1, 0, 0, 44)
end)

for index, wName in ipairs(weaponTypes) do
    local wOptBtn = Instance.new("TextButton")
    wOptBtn.Size = UDim2.new(1, 0, 0, 30)
    wOptBtn.Text = "   " .. wName
    wOptBtn.TextXAlignment = Enum.TextXAlignment.Left
    wOptBtn.Font = Enum.Font.GothamBold
    wOptBtn.TextSize = 12
    wOptBtn.LayoutOrder = index
    wOptBtn.Parent = weaponOptionsList
    addCorner(wOptBtn, 6)

    if wName == selectedWeapon then
        wOptBtn.BackgroundColor3 = BANANA_YELLOW
        wOptBtn.TextColor3 = BANANA_TEXT_ON
    else
        wOptBtn.BackgroundColor3 = Color3.fromRGB(18, 18, 22)
        wOptBtn.TextColor3 = Color3.fromRGB(150, 150, 160)
    end

    wOptBtn.MouseButton1Click:Connect(function()
        selectedWeapon = wName
        _G.SelectWeapon = wName
        weaponDropdownLabel.Text = "Weapon: " .. selectedWeapon
        isWeaponDropdownOpen = false
        weaponArrow.Text = "▼"
        weaponDropdownCard.Size = UDim2.new(1, 0, 0, 44)

        for _, child in pairs(weaponOptionsList:GetChildren()) do
            if child:IsA("TextButton") then
                if string.gsub(child.Text, "^%s+", "") == selectedWeapon then
                    child.BackgroundColor3 = BANANA_YELLOW
                    child.TextColor3 = BANANA_TEXT_ON
                else
                    child.BackgroundColor3 = Color3.fromRGB(18, 18, 22)
                    child.TextColor3 = Color3.fromRGB(150, 150, 160)
                end
            end
        end
    end)
end


-- SELECT TYPE FARM: vị trí đứng tương đối với mục tiêu (Above / Behind / Below).
do
    local farmTypeOptions = {"Above", "Behind", "Below"}
    local selectedType = _G.MHFarmType
    local farmTypeCard = Instance.new("Frame")
    farmTypeCard.Name = "SelectTypeFarmCard"
    farmTypeCard.Size = UDim2.new(1, 0, 0, 44)
    farmTypeCard.BackgroundColor3 = BANANA_CARD
    farmTypeCard.LayoutOrder = 2
    farmTypeCard.ClipsDescendants = true
    farmTypeCard.Parent = settingsPage
    addCorner(farmTypeCard, 8)
    addStroke(farmTypeCard, BANANA_CARD_BORDER, 1.2)

    local farmTypeHeader = Instance.new("TextButton")
    farmTypeHeader.Name = "SelectTypeFarmHeader"
    farmTypeHeader.Size = UDim2.new(1, 0, 0, 44)
    farmTypeHeader.BackgroundTransparency = 1
    farmTypeHeader.Text = ""
    farmTypeHeader.Parent = farmTypeCard

    local farmTypeTitle = Instance.new("TextLabel")
    farmTypeTitle.Size = UDim2.new(1, -125, 1, 0)
    farmTypeTitle.Position = UDim2.new(0, 12, 0, 0)
    farmTypeTitle.BackgroundTransparency = 1
    farmTypeTitle.Text = "Select Type Farm"
    farmTypeTitle.TextColor3 = Color3.fromRGB(245, 245, 245)
    farmTypeTitle.TextSize = 11
    farmTypeTitle.Font = Enum.Font.GothamMedium
    farmTypeTitle.TextXAlignment = Enum.TextXAlignment.Left
    farmTypeTitle.Parent = farmTypeHeader

    local farmTypeSelected = Instance.new("TextLabel")
    farmTypeSelected.Size = UDim2.new(0, 76, 1, 0)
    farmTypeSelected.Position = UDim2.new(1, -112, 0, 0)
    farmTypeSelected.BackgroundTransparency = 1
    farmTypeSelected.Text = selectedType
    farmTypeSelected.TextColor3 = BANANA_YELLOW
    farmTypeSelected.TextSize = 11
    farmTypeSelected.Font = Enum.Font.GothamBold
    farmTypeSelected.TextXAlignment = Enum.TextXAlignment.Right
    farmTypeSelected.Parent = farmTypeHeader

    local farmTypeArrow = Instance.new("TextLabel")
    farmTypeArrow.Size = UDim2.new(0, 24, 1, 0)
    farmTypeArrow.Position = UDim2.new(1, -30, 0, 0)
    farmTypeArrow.BackgroundTransparency = 1
    farmTypeArrow.Text = "▼"
    farmTypeArrow.TextColor3 = BANANA_YELLOW
    farmTypeArrow.TextSize = 10
    farmTypeArrow.Font = Enum.Font.GothamBold
    farmTypeArrow.Parent = farmTypeHeader

    local farmTypeList = Instance.new("Frame")
    farmTypeList.Name = "TypeFarmOptions"
    farmTypeList.Size = UDim2.new(1, -20, 0, 84)
    farmTypeList.Position = UDim2.new(0, 10, 0, 44)
    farmTypeList.BackgroundTransparency = 1
    farmTypeList.Parent = farmTypeCard

    local farmTypeLayout = Instance.new("UIListLayout")
    farmTypeLayout.SortOrder = Enum.SortOrder.LayoutOrder
    farmTypeLayout.Padding = UDim.new(0, 6)
    farmTypeLayout.Parent = farmTypeList

    local farmTypeButtons = {}
    local isFarmTypeOpen = false

    local function refreshFarmTypeButtons()
        farmTypeSelected.Text = selectedType
        for name, button in pairs(farmTypeButtons) do
            local active = name == selectedType
            button.BackgroundColor3 = active and Color3.fromRGB(67, 55, 25) or Color3.fromRGB(18, 18, 22)
            button.TextColor3 = active and BANANA_YELLOW or Color3.fromRGB(155, 155, 165)
        end
    end

    farmTypeHeader.MouseButton1Click:Connect(function()
        isFarmTypeOpen = not isFarmTypeOpen
        farmTypeArrow.Text = isFarmTypeOpen and "▲" or "▼"
        farmTypeCard.Size = isFarmTypeOpen and UDim2.new(1, 0, 0, 138) or UDim2.new(1, 0, 0, 44)
    end)

    for index, typeName in ipairs(farmTypeOptions) do
        local option = Instance.new("TextButton")
        option.Name = "FarmType_" .. typeName
        option.Size = UDim2.new(1, 0, 0, 24)
        option.BackgroundColor3 = Color3.fromRGB(18, 18, 22)
        option.BorderSizePixel = 0
        option.AutoButtonColor = false
        option.Text = "   " .. typeName
        option.TextXAlignment = Enum.TextXAlignment.Left
        option.TextSize = 11
        option.Font = Enum.Font.GothamMedium
        option.LayoutOrder = index
        option.Parent = farmTypeList
        addCorner(option, 6)
        farmTypeButtons[typeName] = option

        option.MouseButton1Click:Connect(function()
            selectedType = typeName
            _G.MHFarmType = typeName
            isFarmTypeOpen = false
            farmTypeArrow.Text = "▼"
            farmTypeCard.Size = UDim2.new(1, 0, 0, 44)
            refreshFarmTypeButtons()
        end)
    end

    refreshFarmTypeButtons()
end

-- HEIGHT SLIDER
local heightSliderCard = Instance.new("Frame")
heightSliderCard.Size = UDim2.new(1, 0, 0, 56)
heightSliderCard.BackgroundColor3 = BANANA_CARD
heightSliderCard.LayoutOrder = 3
heightSliderCard.Parent = settingsPage
addCorner(heightSliderCard, 8)
addStroke(heightSliderCard, BANANA_CARD_BORDER, 1.2)

local sliderTitle = Instance.new("TextLabel")
sliderTitle.Size = UDim2.new(0.65, 0, 0, 28)
sliderTitle.Position = UDim2.new(0, 12, 0, 4)
sliderTitle.BackgroundTransparency = 1
sliderTitle.Text = "Farm Height (Flight Altitude)"
sliderTitle.TextColor3 = Color3.fromRGB(255, 255, 255)
sliderTitle.TextSize = 12
sliderTitle.Font = Enum.Font.GothamBold
sliderTitle.TextXAlignment = Enum.TextXAlignment.Left
sliderTitle.Parent = heightSliderCard

local valueBox = Instance.new("TextBox")
valueBox.Size = UDim2.new(0, 60, 0, 24)
valueBox.Position = UDim2.new(1, -70, 0, 6)
valueBox.BackgroundColor3 = Color3.fromRGB(18, 18, 22)
valueBox.TextColor3 = Color3.fromRGB(255, 255, 255)
valueBox.TextSize = 12
valueBox.Font = Enum.Font.GothamBold
valueBox.Text = tostring(farmDistanceHeight)
valueBox.ClearTextOnFocus = false
valueBox.Parent = heightSliderCard
addCorner(valueBox, 6)

local sliderTrack = Instance.new("TextButton")
sliderTrack.Size = UDim2.new(1, -24, 0, 8)
sliderTrack.Position = UDim2.new(0, 12, 1, -14)
sliderTrack.BackgroundColor3 = Color3.fromRGB(18, 18, 22)
sliderTrack.BorderSizePixel = 0
sliderTrack.Text = ""
sliderTrack.AutoButtonColor = false
sliderTrack.Parent = heightSliderCard
addCorner(sliderTrack, 4)

local sliderFill = Instance.new("Frame")
sliderFill.Size = UDim2.new(math.clamp(tonumber(farmDistanceHeight) or 35, 0, 100) / 100, 0, 1, 0)
sliderFill.BackgroundColor3 = BANANA_YELLOW
sliderFill.BorderSizePixel = 0
sliderFill.Parent = sliderTrack
addCorner(sliderFill, 4)

local isDraggingSlider = false
local function updateSliderValue(inputX)
    local trackAbsPos = sliderTrack.AbsolutePosition.X
    local trackAbsSize = sliderTrack.AbsoluteSize.X
    if trackAbsSize <= 0 then return end
    local relativeX = math.clamp((inputX - trackAbsPos) / trackAbsSize, 0, 1)
    local val = math.floor(relativeX * 100)
    farmDistanceHeight = val
    valueBox.Text = tostring(val)
    sliderFill.Size = UDim2.new(relativeX, 0, 1, 0)
end

sliderTrack.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
        isDraggingSlider = true
        updateSliderValue(input.Position.X)
    end
end)

UserInputService.InputChanged:Connect(function(input)
    if isDraggingSlider and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
        updateSliderValue(input.Position.X)
    end
end)

UserInputService.InputEnded:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
        isDraggingSlider = false
    end
end)

valueBox.FocusLost:Connect(function()
    local num = tonumber(valueBox.Text)
    if num then
        num = math.clamp(math.floor(num), 0, 100)
        farmDistanceHeight = num
        valueBox.Text = tostring(num)
        sliderFill.Size = UDim2.new(num / 100, 0, 1, 0)
    else
        valueBox.Text = tostring(farmDistanceHeight)
    end
end)

local function createInputFeature(parentPage, title, defaultVal, layoutOrder, callback)
    local inputCard = Instance.new("Frame")
    inputCard.Size = UDim2.new(1, 0, 0, 38)
    inputCard.BackgroundColor3 = BANANA_CARD
    inputCard.LayoutOrder = layoutOrder
    inputCard.Parent = parentPage
    addCorner(inputCard, 6)

    local inputTitle = Instance.new("TextLabel")
    inputTitle.Size = UDim2.new(0.55, 0, 1, 0)
    inputTitle.Position = UDim2.new(0, 12, 0, 0)
    inputTitle.BackgroundTransparency = 1
    inputTitle.Text = title
    inputTitle.TextColor3 = Color3.fromRGB(255, 255, 255)
    inputTitle.TextSize = 12
    inputTitle.Font = Enum.Font.GothamMedium
    inputTitle.TextXAlignment = Enum.TextXAlignment.Left
    inputTitle.Parent = inputCard

    local textBox = Instance.new("TextBox")
    textBox.Size = UDim2.new(0, 110, 0, 26)
    textBox.Position = UDim2.new(1, -120, 0.5, -13)
    textBox.BackgroundColor3 = BANANA_SIDEBAR
    textBox.TextColor3 = Color3.fromRGB(255, 255, 255)
    textBox.TextSize = 12
    textBox.Font = Enum.Font.GothamMedium
    textBox.Text = tostring(defaultVal)
    textBox.ClearTextOnFocus = false
    textBox.Parent = inputCard
    addCorner(textBox, 6)
    local boxStroke = addStroke(textBox, BANANA_CARD_BORDER, 1)
    textBox.Focused:Connect(function()
        TweenService:Create(boxStroke, TweenInfo.new(0.12), {Color = BANANA_YELLOW}):Play()
    end)

    textBox.FocusLost:Connect(function()
        TweenService:Create(boxStroke, TweenInfo.new(0.12), {Color = BANANA_CARD_BORDER}):Play()
        local val = tonumber(textBox.Text)
        if val then
            callback(val)
        else
            textBox.Text = tostring(defaultVal)
            callback(defaultVal)
        end
    end)
end

-- =========================================================
-- TEAM SELECT: chọn phe Hải tặc / Hải quân + tự động chọn phe
-- Dùng CommF_ / SetTeam và kiểm tra lại LocalPlayer.Team trước khi báo thành công.
-- Đóng gói trong hàm riêng để tránh tăng số local của script chính.
-- =========================================================
;(function()
    local teamState = {
        selected = (_G.MinhHubSelectedTeam == "Marines") and "Marines" or "Pirates",
        enabled = (_G.MinhHubAutoSelectTeam ~= false),
        lastAttempt = 0,
        attempts = 0,
        message = "Chọn phe mong muốn rồi bật Auto Select Team",
        statusLabel = nil,
        buttons = {},
    }

    local teamLabels = {
        Pirates = "🏴‍☠️ Pirates",
        Marines = "⚓ Marines",
    }

    local function persistTeam()
        local st = _G.MinhHubSettings
        if st then
            st.data.team = teamState.selected
            st.data.autoTeam = teamState.enabled
            st.save()
        end
    end

    local function displayTeam(teamName)
        if teamName == "Pirates" then return "Pirates" end
        if teamName == "Marines" then return "Marines" end
        return "No team selected"
    end

    local function getCurrentTeamName()
        local team = LocalPlayer and LocalPlayer.Team
        return team and team.Name or nil
    end

    local function refreshTeamButtons()
        for teamName, button in pairs(teamState.buttons) do
            local selected = teamName == teamState.selected
            button.BackgroundColor3 = selected and BANANA_YELLOW or BANANA_SIDEBAR
            button.TextColor3 = selected and BANANA_TEXT_ON or Color3.fromRGB(190, 194, 205)
            button.Text = (selected and "✓ " or "  ") .. teamLabels[teamName]
        end
    end

    local function refreshTeamStatus()
        if not teamState.statusLabel or not teamState.statusLabel.Parent then return end
        local current = getCurrentTeamName()
        teamState.statusLabel.Text = "Current: " .. displayTeam(current)
            .. "  |  Target: " .. displayTeam(teamState.selected)
            .. "\nStatus: " .. tostring(teamState.message)
            .. "  •  Auto: " .. (teamState.enabled and "BẬT" or "TẮT")
    end

    local teamCard = Instance.new("Frame")
    teamCard.Name = "TeamSelectorCard"
    teamCard.Size = UDim2.new(1, 0, 0, 106)
    teamCard.BackgroundColor3 = BANANA_CARD
    teamCard.BackgroundTransparency = 0.2
    teamCard.LayoutOrder = 5
    teamCard.Parent = settingsPage
    addCorner(teamCard, 8)
    addStroke(teamCard, BANANA_CARD_BORDER, 1.2)

    local teamTitle = Instance.new("TextLabel")
    teamTitle.Name = "TeamSelectorTitle"
    teamTitle.Size = UDim2.new(1, -20, 0, 22)
    teamTitle.Position = UDim2.new(0, 12, 0, 4)
    teamTitle.BackgroundTransparency = 1
    teamTitle.Text = "Select Team"
    teamTitle.TextColor3 = Color3.fromRGB(255, 255, 255)
    teamTitle.TextSize = 12
    teamTitle.Font = Enum.Font.GothamBold
    teamTitle.TextXAlignment = Enum.TextXAlignment.Left
    teamTitle.Parent = teamCard

    local function makeTeamButton(teamName, xPosition)
        local button = Instance.new("TextButton")
        button.Name = teamName .. "TeamButton"
        button.Size = UDim2.new(0.5, -18, 0, 28)
        button.Position = xPosition
        button.BackgroundColor3 = BANANA_SIDEBAR
        button.BorderSizePixel = 0
        button.AutoButtonColor = false
        button.Text = teamLabels[teamName]
        button.TextColor3 = Color3.fromRGB(190, 194, 205)
        button.TextSize = 11
        button.Font = Enum.Font.GothamBold
        button.Parent = teamCard
        addCorner(button, 6)
        addStroke(button, BANANA_CARD_BORDER, 1)
        teamState.buttons[teamName] = button

        button.MouseButton1Click:Connect(function()
            teamState.selected = teamName
            _G.MinhHubSelectedTeam = teamName
            teamState.lastAttempt = 0
            teamState.attempts = 0
            teamState.message = "Selected target: " .. displayTeam(teamName)
            persistTeam()
            refreshTeamButtons()
            refreshTeamStatus()
        end)
        return button
    end

    makeTeamButton("Pirates", UDim2.new(0, 10, 0, 29))
    makeTeamButton("Marines", UDim2.new(0.5, 8, 0, 29))

    local teamStatus = Instance.new("TextLabel")
    teamStatus.Name = "TeamSelectorStatus"
    teamStatus.Size = UDim2.new(1, -20, 0, 39)
    teamStatus.Position = UDim2.new(0, 10, 0, 62)
    teamStatus.BackgroundTransparency = 1
    teamStatus.Text = "Reading team information..."
    teamStatus.TextColor3 = Color3.fromRGB(180, 185, 198)
    teamStatus.TextSize = 10
    teamStatus.Font = Enum.Font.Gotham
    teamStatus.TextWrapped = true
    teamStatus.TextXAlignment = Enum.TextXAlignment.Left
    teamStatus.TextYAlignment = Enum.TextYAlignment.Top
    teamStatus.Parent = teamCard
    teamState.statusLabel = teamStatus

    refreshTeamButtons()
    refreshTeamStatus()

    createToggleFeature(settingsPage, "AutoSelectTeamToggle", "Auto Select Team",
        "Automatically select the team marked above (Pirates or Marines)", 4, teamState.enabled, function(state)
            teamState.enabled = state
            _G.MinhHubAutoSelectTeam = state
            teamState.lastAttempt = 0
            teamState.attempts = 0
            if state then
                teamState.message = "Automatically selecting " .. displayTeam(teamState.selected)
            else
                teamState.message = "Auto Select Team disabled"
            end
            persistTeam()
            refreshTeamStatus()
        end)

    -- Tách vòng thử chọn phe khỏi giao diện để không làm treo menu.
    _G.MHSpawn(function()
        while task.wait(0.75) do
            pcall(function()
                refreshTeamStatus()
                if not teamState.enabled then return end

                local currentTeam = getCurrentTeamName()
                if currentTeam == teamState.selected then
                    teamState.message = "Đã ở đúng phe"
                    teamState.lastAttempt = tick()
                    teamState.attempts = 0
                    refreshTeamStatus()
                    return
                end

                -- Hết 5 lần thì nghỉ 30 giây rồi thử lại (không bỏ cuộc vĩnh viễn)
                if teamState.attempts >= 5 then
                    if tick() - teamState.lastAttempt < 30 then
                        teamState.message = "Chưa đổi được phe; sẽ thử lại sau ít giây"
                        refreshTeamStatus()
                        return
                    end
                    teamState.attempts = 0
                end
                if tick() - teamState.lastAttempt < 4 then return end

                -- Chờ game + remote sẵn sàng (server mới load chậm) trước khi tính lượt thử
                local remotes = ReplicatedStorage:FindFirstChild("Remotes")
                local commF = remotes and remotes:FindFirstChild("CommF_")
                if not game:IsLoaded() or not commF or not commF:IsA("RemoteFunction") then
                    teamState.message = "Đang chờ game/Remote chọn phe sẵn sàng..."
                    refreshTeamStatus()
                    return
                end

                teamState.lastAttempt = tick()
                teamState.attempts = teamState.attempts + 1
                teamState.message = "Đang gửi yêu cầu chọn phe (" .. tostring(teamState.attempts) .. "/5)..."
                refreshTeamStatus()

                local ok, err = pcall(function()
                    return commF:InvokeServer("SetTeam", teamState.selected)
                end)
                task.wait(0.25)
                if getCurrentTeamName() == teamState.selected then
                    teamState.message = "Đã chọn thành công " .. displayTeam(teamState.selected)
                elseif ok then
                    teamState.message = "The server has not switched teams; retrying"
                else
                    teamState.message = "Request failed; retrying"
                    warn("[Minh Hub] Auto Select Team error: " .. tostring(err))
                end
                refreshTeamStatus()
            end)
        end
    end)
end)()


createToggleFeature(settingsPage, nil, "Fast Attack", "Very fast, no-delay attacks for Melee, Sword, and Blox Fruit", 11, fastAttackEnabled, function(state) fastAttackEnabled = state end)

-- ==================== DODGE CONFIG GLOBAL ====================
createToggleFeature(settingsPage, nil, "Auto Buso Haki", "Automatically activate Armament Haki", 21, autoHakiEnabled, function(state)
    autoHakiEnabled = state
end)
createToggleFeature(settingsPage, nil, "Auto Observation Haki", "Automatically activate Observation Haki / Instinct (E key)", 22, autoObservationEnabled, function(state)
    autoObservationEnabled = state
    if state then
        observationState.lastTry = 0
        _G.MHSpawn(function()
            task.wait(0.15)
            if ensureObservation then pcall(ensureObservation) end
        end)
    end
end)
-- =========================================================
-- XÓA SƯƠNG MÙ: chỉnh Lighting Fog và Atmosphere ở phía client
-- Bật: giảm sương mù để nhìn xa rõ hơn.
-- Tắt: khôi phục giá trị ban đầu được lưu trước khi bật.
-- =========================================================
do
    local Lighting = game:GetService("Lighting")
    local fogEnabled = false
    local originalFogStart, originalFogEnd
    local atmosphereOriginals = {}
    local atmosphereAddedConnection

    local function applyNoFogToAtmosphere(obj)
        if not obj or not obj:IsA("Atmosphere") then return end
        if not atmosphereOriginals[obj] then
            atmosphereOriginals[obj] = {
                Density = obj.Density,
                Haze = obj.Haze,
                Glare = obj.Glare,
            }
        end
        pcall(function()
            obj.Density = 0
            obj.Haze = 0
            obj.Glare = 0
        end)
    end

    local function setNoFog(enabled)
        if enabled == fogEnabled then return end
        fogEnabled = enabled

        if enabled then
            originalFogStart = Lighting.FogStart
            originalFogEnd = Lighting.FogEnd
            table.clear(atmosphereOriginals)

            pcall(function()
                Lighting.FogStart = 0
                Lighting.FogEnd = 1000000
            end)
            for _, obj in ipairs(Lighting:GetDescendants()) do
                if obj:IsA("Atmosphere") then
                    applyNoFogToAtmosphere(obj)
                end
            end
            if atmosphereAddedConnection then
                atmosphereAddedConnection:Disconnect()
                atmosphereAddedConnection = nil
            end
            atmosphereAddedConnection = Lighting.DescendantAdded:Connect(function(obj)
                if fogEnabled then applyNoFogToAtmosphere(obj) end
            end)
        else
            if atmosphereAddedConnection then
                atmosphereAddedConnection:Disconnect()
                atmosphereAddedConnection = nil
            end
            pcall(function()
                if originalFogStart ~= nil then Lighting.FogStart = originalFogStart end
                if originalFogEnd ~= nil then Lighting.FogEnd = originalFogEnd end
            end)
            for atmosphere, values in pairs(atmosphereOriginals) do
                if atmosphere and atmosphere.Parent then
                    pcall(function()
                        atmosphere.Density = values.Density
                        atmosphere.Haze = values.Haze
                        atmosphere.Glare = values.Glare
                    end)
                end
            end
            table.clear(atmosphereOriginals)
        end
    end

    createToggleFeature(settingsPage, nil, "Remove Fog", "Reduce Fog/Atmosphere for clearer long-distance vision", 34, false, function(state)
        setNoFog(state)
    end)
end


-- WALK ON WATER: phóng to mặt nước (WaterBase-Plane) để đứng/đi trên nước
_G.WalkonWater = true

-- Chỉ áp dụng 1 lần (khi load script, và 1 lần mỗi khi bấm bật/tắt), không lặp liên tục
function Q.applyWalkOnWater()
    pcall(function()
        local map = workspace:FindFirstChild("Map") or workspace:WaitForChild("Map", 15)
        local water = map and (map:FindFirstChild("WaterBase-Plane") or map:WaitForChild("WaterBase-Plane", 15))
        if water then
            if _G.WalkonWater then
                water.Size = Vector3.new(1000, 112, 1000)
            else
                water.Size = Vector3.new(1000, 80, 1000)
            end
        end
    end)
end

createToggleFeature(settingsPage, "WalkOnWaterToggle", "Walk On Water", "Stand and walk on water", 31, _G.WalkonWater, function(state)
    _G.WalkonWater = state
    _G.MHSpawn(Q.applyWalkOnWater)
end)

_G.MHSpawn(Q.applyWalkOnWater)

-- XUYÊN TƯỜNG (NOCLIP): mặc định BẬT, lưu vào MinhHub_Settings.json
Q.NOCLIP = { on = true, orig = setmetatable({}, {__mode = "k"}), parts = {}, char = nil, at = 0 }
do
    local nc = Q.NOCLIP
    local st0 = _G.MinhHubSettings
    if st0 and st0.data.noclip ~= nil then nc.on = (st0.data.noclip == true) end

    function nc.restore()
        for part in pairs(nc.orig) do
            if part.Parent then pcall(function() part.CanCollide = true end) end
        end
        table.clear(nc.orig)
    end

    RunService.Stepped:Connect(function()
        local char = LocalPlayer.Character
        if not char then return end
        if not nc.on then
            if next(nc.orig) then nc.restore() end
            return
        end
        if nc.char ~= char or tick() - nc.at > 0.5 then
            nc.char, nc.at, nc.parts = char, tick(), {}
            for _, p in ipairs(char:GetDescendants()) do
                if p:IsA("BasePart") then nc.parts[#nc.parts + 1] = p end
            end
        end
        for _, p in ipairs(nc.parts) do
            if p.Parent and p.CanCollide then
                nc.orig[p] = true
                p.CanCollide = false
            end
        end
    end)

    createToggleFeature(settingsPage, "NoclipToggle", "Noclip",
        "Move through walls and obstacles (the character can still stand on the ground)", 35, nc.on, function(state)
            nc.on = state
            local st = _G.MinhHubSettings
            if st then st.data.noclip = state; st.save() end
            if not state then nc.restore() end
        end)
end
createToggleFeature(settingsPage, nil, "Auto Race V3", "Automatically use the Race V3 skill (T key)", 23, autoRaceV3Enabled, function(state) autoRaceV3Enabled = state end)
createToggleFeature(settingsPage, nil, "Auto Race V4", "Automatically activate Race V4 awakening (Y key)", 24, autoRaceV4Enabled, function(state) autoRaceV4Enabled = state end)
createToggleFeature(settingsPage, nil, "Anti AFK", "Prevent AFK disconnections automatically", 32, autoAfkEnabled, function(state) autoAfkEnabled = state end)
createToggleFeature(settingsPage, "AutoRaceV2Toggle", "Auto Upgrade Race V2 (Experimental)", "Sea 2, Lv 850+: Alchemist quest -> collect 3 flowers -> Wenlocktoad. Logs steps to console [RaceV2]", 33, false, function(state)
    _G.AutoRaceV2 = state
end)
createToggleFeature(settingsPage, "AutoRejoinToggle", "Auto Rejoin", "Automatically rejoin the server when disconnected / kicked / error prompt appears", 32, true, function(state) _G.AutoRejoin = state end)
createInputFeature(settingsPage, "Fly Speed (60-350)", flySpeed, 5, function(val)
    flySpeed = math.clamp(math.floor(tonumber(val) or 190), 60, 350)
end)
createInputFeature(settingsPage, "Fast Attack Targets", maxAttackTargets, 13, function(val)
    maxAttackTargets = math.clamp(math.floor(tonumber(val) or 2), 1, 6)
end)
createInputFeature(settingsPage, "Fast Attack Delay (0.02-0.3s)", 0.05, 13, function(val)
    local v = math.clamp(tonumber(val) or 0.05, 0.02, 0.3)
    FA.interval = v
    FA.gunClickInterval = math.max(0.04, v * 1.4)
end)
createToggleFeature(settingsPage, nil, "Fast Attack Players", "Fast-attack nearby players alongside mobs", 14, FA.playerEnabled, function(state) FA.playerEnabled = state end)
createToggleFeature(settingsPage, "AutoClickGunToggle", "Auto Click Gun", "Fire the gun like a real M1 click (virtual click + tool activation, aimed at the mob)", 14, true, function(state)
    FA.gunClickEnabled = state
end)
createToggleFeature(settingsPage, nil, "Auto Fast Attack", "Enable Fast Attack while farming and attack targets in range automatically", 12, FA.auto, function(state)
    FA.auto = state
    if state then fastAttackEnabled = true end
end)
createInputFeature(settingsPage, "Fast Attack Players Targets", FA.maxPlayers, 15, function(val)
    FA.maxPlayers = math.clamp(math.floor(tonumber(val) or 2), 1, 4)
end)
createInputFeature(settingsPage, "Underwater City Gate Wait (s)", Q.PORTAL_WAIT, 33, function(val)
    Q.PORTAL_WAIT = math.clamp(tonumber(val) or 6, 1, 30)
end)

-- =========================================================
--                      REDEEM CODE
-- =========================================================
-- Hàng "Redeem Code" + nút "Click" (tab Config).
--  * Ô nhập có chữ  -> chỉ nhập đúng code đó.
--  * Ô nhập để trống -> nhập lần lượt toàn bộ code trong REDEEM_CODES.
-- Code hết hạn sẽ bị server từ chối (không gây lỗi). Bạn tự thêm/xoá code trong bảng bên dưới.
-- Bọc trong hàm ẩn danh để không tốn thêm biến local ở cấp cao nhất (giới hạn 200 local của Luau).
;(function()
    local REDEEM_CODES = {
        "Sub2Fer999", "Enyu_is_Pro", "Magicbus", "JCWK", "Starcodeheo",
        "Bluxxy", "fudd10_v2", "Sub2UncleKizaru", "TantaiGaming", "kittgaming",
        "Axiore", "StrawHatMaine", "Sub2Daigrock", "Sub2OfficialNoobie",
        "SUB2GAMERROBOT_EXP1", "SUB2NOOBMASTER123", "THEGREATACE", "BIGNEWS",
    }
    local REDEEM_DELAY = 0.7   -- giây chờ giữa 2 code (tránh bị server chặn spam)

    local redeemBusy = false
    local statusLabel, clickBtn, codeBox

    local function notify(text)
        pcall(function()
            game:GetService("StarterGui"):SetCore("SendNotification", {
                Title = "Redeem Code", Text = text, Duration = 5,
            })
        end)
    end

    local function setStatus(text)
        if statusLabel then statusLabel.Text = text end
    end

    -- Gửi 1 code lên server (có timeout để không treo vĩnh viễn)
    local function redeemOne(code)
        local remotes = ReplicatedStorage:FindFirstChild("Remotes")
        local remote  = remotes and remotes:FindFirstChild("Redeem")
        if not remote then return false, "Không tìm thấy Remotes.Redeem" end

        local done, ok, res = false, false, nil
        _G.MHSpawn(function()
            ok, res = pcall(function() return remote:InvokeServer(code) end)
            done = true
        end)

        local t0 = tick()
        while not done and tick() - t0 < 6 do task.wait(0.05) end
        if not done then return false, "Server không phản hồi" end
        if not ok then return false, tostring(res) end
        return true, res
    end

    local function redeemCodes(list)
        if redeemBusy then return end
        redeemBusy = true
        clickBtn.Text = "..."

        local sent = 0
        pcall(function()
            for i, code in ipairs(list) do
                setStatus("Đang nhập " .. i .. "/" .. #list .. ": " .. code)
                local ok, res = redeemOne(code)
                if ok then sent = sent + 1 end
                print("[Redeem]", code, "->", ok and tostring(res) or ("LỖI: " .. tostring(res)))
                task.wait(REDEEM_DELAY)
            end
        end)

        setStatus("Xong: đã gửi " .. sent .. "/" .. #list .. " code (xem kết quả ở F9)")
        notify("Đã gửi " .. sent .. "/" .. #list .. " code. Xem F9 để biết code nào nhận được.")
        clickBtn.Text = "Click"
        redeemBusy = false
    end

    -- Config có nhiều thẻ -> cho tự giãn vùng cuộn để không bị cắt mất thẻ cuối
    settingsPage.AutomaticCanvasSize = Enum.AutomaticSize.Y
    settingsPage.CanvasSize = UDim2.new(0, 0, 0, 0)

    -- Ô nhập code tuỳ chọn
    local inputCard = Instance.new("Frame")
    inputCard.Name = "RedeemInputCard"
    inputCard.Size = UDim2.new(1, 0, 0, 38)
    inputCard.BackgroundColor3 = BANANA_CARD
    inputCard.LayoutOrder = 51
    inputCard.Parent = settingsPage
    addCorner(inputCard, 6)
    addStroke(inputCard, BANANA_CARD_BORDER, 1).Transparency = 0.35

    local inputTitle = Instance.new("TextLabel")
    inputTitle.Size = UDim2.new(0.4, 0, 1, 0)
    inputTitle.Position = UDim2.new(0, 12, 0, 0)
    inputTitle.BackgroundTransparency = 1
    inputTitle.Text = "Enter code (optional)"
    inputTitle.TextColor3 = Color3.fromRGB(255, 255, 255)
    inputTitle.TextSize = 12
    inputTitle.Font = Enum.Font.GothamMedium
    inputTitle.TextXAlignment = Enum.TextXAlignment.Left
    inputTitle.Parent = inputCard

    codeBox = Instance.new("TextBox")
    codeBox.Size = UDim2.new(0.55, -12, 0, 26)
    codeBox.Position = UDim2.new(0.45, 0, 0.5, -13)
    codeBox.BackgroundColor3 = BANANA_SIDEBAR
    codeBox.TextColor3 = Color3.fromRGB(255, 255, 255)
    codeBox.PlaceholderText = "Leave blank = redeem all"
    codeBox.PlaceholderColor3 = Color3.fromRGB(130, 130, 140)
    codeBox.Text = ""
    codeBox.TextSize = 12
    codeBox.Font = Enum.Font.GothamMedium
    codeBox.ClearTextOnFocus = false
    codeBox.Parent = inputCard
    addCorner(codeBox, 6)
    local boxStroke = addStroke(codeBox, BANANA_CARD_BORDER, 1)
    codeBox.Focused:Connect(function()
        TweenService:Create(boxStroke, TweenInfo.new(0.12), {Color = BANANA_YELLOW}):Play()
    end)
    codeBox.FocusLost:Connect(function()
        TweenService:Create(boxStroke, TweenInfo.new(0.12), {Color = BANANA_CARD_BORDER}):Play()
    end)

    -- Hàng "Redeem Code" + nút "Click"
    local row = Instance.new("Frame")
    row.Name = "RedeemRow"
    row.Size = UDim2.new(1, 0, 0, 50)
    row.BackgroundColor3 = BANANA_CARD
    row.LayoutOrder = 52
    row.Parent = settingsPage
    addCorner(row, 8)
    addStroke(row, BANANA_CARD_BORDER, 1).Transparency = 0.35

    local rowTitle = Instance.new("TextLabel")
    rowTitle.Size = UDim2.new(1, -110, 0, 20)
    rowTitle.Position = UDim2.new(0, 12, 0, 6)
    rowTitle.BackgroundTransparency = 1
    rowTitle.Text = "Redeem Code"
    rowTitle.TextColor3 = Color3.fromRGB(255, 255, 255)
    rowTitle.TextSize = 12
    rowTitle.Font = Enum.Font.GothamMedium
    rowTitle.TextXAlignment = Enum.TextXAlignment.Left
    rowTitle.Parent = row

    statusLabel = Instance.new("TextLabel")
    statusLabel.Size = UDim2.new(1, -110, 0, 16)
    statusLabel.Position = UDim2.new(0, 12, 0, 28)
    statusLabel.BackgroundTransparency = 1
    statusLabel.Text = "Click to redeem codes"
    statusLabel.TextColor3 = Color3.fromRGB(140, 140, 156)
    statusLabel.TextSize = 10
    statusLabel.Font = Enum.Font.Gotham
    statusLabel.TextXAlignment = Enum.TextXAlignment.Left
    statusLabel.TextTruncate = Enum.TextTruncate.AtEnd
    statusLabel.Parent = row

    clickBtn = Instance.new("TextButton")
    clickBtn.Size = UDim2.new(0, 84, 0, 30)
    clickBtn.Position = UDim2.new(1, -96, 0.5, -15)
    clickBtn.BackgroundColor3 = BANANA_YELLOW
    clickBtn.Text = "Click"
    clickBtn.TextColor3 = BANANA_TEXT_ON
    clickBtn.TextSize = 12
    clickBtn.Font = Enum.Font.GothamBold
    clickBtn.AutoButtonColor = false
    clickBtn.Parent = row
    addCorner(clickBtn, 8)
    addStroke(clickBtn, Color3.fromRGB(150, 118, 20), 1.5)

    clickBtn.MouseEnter:Connect(function()
        TweenService:Create(clickBtn, TweenInfo.new(0.12), {BackgroundColor3 = Color3.fromRGB(255, 226, 110)}):Play()
    end)
    clickBtn.MouseLeave:Connect(function()
        TweenService:Create(clickBtn, TweenInfo.new(0.12), {BackgroundColor3 = BANANA_YELLOW}):Play()
    end)

    clickBtn.MouseButton1Click:Connect(function()
        if redeemBusy then return end
        local typed = (codeBox.Text:gsub("%s+", ""))
        _G.MHSpawn(function()
            if typed ~= "" then
                redeemCodes({typed})
            else
                redeemCodes(REDEEM_CODES)
            end
        end)
    end)
end)()

-- HOÀN THIỆN GIAO DIỆN (viền thẻ, hover, thông báo)
do
    -- thẻ nào chưa có viền thì thêm viền mảnh cho đồng bộ
    for _, data in pairs(tabs) do
        for _, card in ipairs(data.Page:GetChildren()) do
            if card:IsA("Frame") and not card:FindFirstChildOfClass("UIStroke") then
                local st = addStroke(card, BANANA_CARD_BORDER, 1)
                st.Transparency = 0.35
            end
        end
        data.Page.ScrollBarImageTransparency = 0.25
    end

    -- hover cho nút đóng / thu nhỏ
    closeBtn.MouseEnter:Connect(function()
        TweenService:Create(closeBtn, TweenInfo.new(0.12), {BackgroundColor3 = Color3.fromRGB(205, 62, 62), TextColor3 = Color3.fromRGB(255, 255, 255)}):Play()
    end)
    closeBtn.MouseLeave:Connect(function()
        TweenService:Create(closeBtn, TweenInfo.new(0.12), {BackgroundColor3 = BANANA_CARD, TextColor3 = Color3.fromRGB(200, 200, 200)}):Play()
    end)
    minimizeBtn.MouseEnter:Connect(function()
        TweenService:Create(minimizeBtn, TweenInfo.new(0.12), {BackgroundColor3 = BANANA_YELLOW, TextColor3 = BANANA_TEXT_ON}):Play()
    end)
    minimizeBtn.MouseLeave:Connect(function()
        TweenService:Create(minimizeBtn, TweenInfo.new(0.12), {BackgroundColor3 = BANANA_CARD, TextColor3 = Color3.fromRGB(200, 200, 200)}):Play()
    end)

    -- thông báo nhỏ khi tải xong
    local toast = Instance.new("TextLabel")
    toast.Name = "MinhHubToast"
    toast.AnchorPoint = Vector2.new(0.5, 0)
    toast.Size = UDim2.new(0, 230, 0, 34)
    toast.Position = UDim2.new(0.5, 0, 0, -50)
    toast.BackgroundColor3 = BANANA_BG
    toast.Text = "Minh Hub - Blox Fruits is ready"
    toast.TextColor3 = BANANA_YELLOW
    toast.TextSize = 12
    toast.Font = Enum.Font.GothamBold
    toast.Parent = screenGui
    addCorner(toast, 17)
    addStroke(toast, BANANA_YELLOW, 1.5)
    TweenService:Create(toast, TweenInfo.new(0.35, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {Position = UDim2.new(0.5, 0, 0, 18)}):Play()
    task.delay(3, function()
        local out = TweenService:Create(toast, TweenInfo.new(0.25), {Position = UDim2.new(0.5, 0, 0, -50)})
        out:Play()
        out.Completed:Connect(function() toast:Destroy() end)
    end)
end

-- KÉO THẢ & TOGGLE MENU
local dragging, dragInput, dragStart, startPos
local function updateInput(input)
    local delta = input.Position - dragStart
    mainFrame.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
end

header.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
        dragging = true; dragStart = input.Position; startPos = mainFrame.Position
        input.Changed:Connect(function()
            if input.UserInputState == Enum.UserInputState.End then dragging = false end
        end)
    end
end)

header.InputChanged:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then dragInput = input end
end)

UserInputService.InputChanged:Connect(function(input)
    if input == dragInput and dragging then updateInput(input) end
end)

local menuVisible, isMinimized = true, false
local function toggleMenu()
    menuVisible = not menuVisible
    _G.MinhHubUserHidden = not menuVisible   -- failsafe/safety không được tự bật lại menu khi người dùng đã tắt
    local scale = mainFrame:FindFirstChild("MenuScale")
    if not scale then
        mainFrame.Visible = menuVisible
        return
    end
    if menuVisible then
        scale.Scale = 0.88
        mainFrame.Visible = true
        TweenService:Create(scale, TweenInfo.new(0.24, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {Scale = (MH and MH.maxed) and 1.25 or 1}):Play()
    else
        local t = TweenService:Create(scale, TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {Scale = 0.9})
        t:Play()
        t.Completed:Connect(function()
            if not menuVisible then mainFrame.Visible = false end
        end)
        -- Dự phòng: nếu sự kiện Completed không bắn (tween bị hủy), vẫn ẩn hẳn sau 0,25s
        task.delay(0.25, function()
            if not menuVisible then mainFrame.Visible = false end
        end)
    end
end
-- Bất biến: menu đang ở trạng thái "tắt" thì không có đoạn nào được phép làm nó hiện lại.
mainFrame:GetPropertyChangedSignal("Visible"):Connect(function()
    if menuVisible == false and mainFrame.Visible then
        mainFrame.Visible = false
    end
end)

-- Phím HOME bật/tắt menu (bỏ qua khi đang gõ trong ô nhập)
UserInputService.InputBegan:Connect(function(input, gameProcessed)
    if input.KeyCode == Enum.KeyCode.Home and not UserInputService:GetFocusedTextBox() then
        pcall(toggleMenu)
    end
end)

minimizeBtn.MouseButton1Click:Connect(function()
    isMinimized = not isMinimized
    minimizeBtn.Text = isMinimized and "+" or "—"
    TweenService:Create(mainFrame, TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
        {Size = isMinimized and UDim2.new(0, MH.W, 0, MH.HEAD) or UDim2.new(0, MH.W, 0, MH.H)}):Play()
    sidebar.Visible = not isMinimized
    pagesFolder.Visible = not isMinimized
    pageTitle.Visible = not isMinimized
    for _, nm in ipairs({"SidebarLine", "TitleUnderline"}) do
        local o = mainFrame:FindFirstChild(nm)
        if o then o.Visible = not isMinimized end
    end
end)

-- Nút ▢: phóng to / thu về kích thước thường (đổi tỷ lệ cả cửa sổ)
MH.maxed = false
MH.maxBtn.MouseButton1Click:Connect(function()
    MH.maxed = not MH.maxed
    local sc = mainFrame:FindFirstChild("MenuScale")
    if sc then
        TweenService:Create(sc, TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {Scale = MH.maxed and 1.25 or 1}):Play()
    end
end)

toggleBtn.MouseButton1Click:Connect(function() if _G.MHBtnDragged then return end toggleMenu() end)
-- Nút ✕: hỏi xác nhận rồi XÓA hẳn menu (muốn chỉ ẩn thì dùng nút nổi toggle)
do
    local confirm = Instance.new("Frame")
    confirm.Name = "CloseConfirm"
    confirm.Visible = false
    confirm.ZIndex = 500
    confirm.Active = true
    confirm.Size = UDim2.new(1, 0, 1, 0)
    confirm.BackgroundColor3 = Color3.new(0, 0, 0)
    confirm.BackgroundTransparency = 0.45
    confirm.BorderSizePixel = 0
    confirm.Parent = mainFrame
    do local c = Instance.new("UICorner") c.CornerRadius = UDim.new(0, 12) c.Parent = confirm end

    local box = Instance.new("Frame")
    box.ZIndex = 501
    box.AnchorPoint = Vector2.new(0.5, 0.5)
    box.Position = UDim2.new(0.5, 0, 0.5, 0)
    box.Size = UDim2.new(0, 300, 0, 138)
    box.BackgroundColor3 = Color3.fromRGB(26, 28, 38)
    box.BorderSizePixel = 0
    box.Parent = confirm
    do local c = Instance.new("UICorner") c.CornerRadius = UDim.new(0, 12) c.Parent = box end
    do local st = Instance.new("UIStroke") st.Color = Color3.fromRGB(205, 62, 62) st.Thickness = 1.5 st.Transparency = 0.2 st.Parent = box end

    local function lbl(txt, size, font, color, y, h)
        local l = Instance.new("TextLabel")
        l.ZIndex = 502
        l.BackgroundTransparency = 1
        l.Position = UDim2.new(0, 14, 0, y)
        l.Size = UDim2.new(1, -28, 0, h)
        l.Text = txt
        l.TextSize = size
        l.Font = font
        l.TextColor3 = color
        l.TextWrapped = true
        l.Parent = box
        return l
    end
    lbl("Xóa menu?", 18, Enum.Font.GothamBold, Color3.new(1, 1, 1), 14, 24)
    lbl("Tất cả chức năng sẽ được tắt và menu bị xóa. Muốn dùng lại chỉ cần chạy lại script.", 12, Enum.Font.Gotham, Color3.fromRGB(190, 194, 208), 44, 40)

    local function btn(txt, x, color)
        local b = Instance.new("TextButton")
        b.ZIndex = 502
        b.AutoButtonColor = true
        b.Position = UDim2.new(0, x, 1, -42)
        b.Size = UDim2.new(0.5, -20, 0, 30)
        b.BackgroundColor3 = color
        b.BorderSizePixel = 0
        b.Text = txt
        b.TextSize = 13
        b.Font = Enum.Font.GothamBold
        b.TextColor3 = Color3.new(1, 1, 1)
        b.Parent = box
        local c = Instance.new("UICorner") c.CornerRadius = UDim.new(0, 8) c.Parent = b
        return b
    end
    local noBtn  = btn("Hủy", 14, Color3.fromRGB(52, 56, 72))
    local yesBtn = btn("Xóa menu", 0, Color3.fromRGB(205, 62, 62))
    yesBtn.Position = UDim2.new(0.5, 6, 1, -42)

    closeBtn.MouseButton1Click:Connect(function() confirm.Visible = true end)
    noBtn.MouseButton1Click:Connect(function() confirm.Visible = false end)
    yesBtn.MouseButton1Click:Connect(function()
        yesBtn.Active = false
        -- TẮT TẤT CẢ chức năng đang bật (gọi callback tắt của từng toggle)
        for _, tg in ipairs(Q.allToggles or {}) do
            pcall(function() if tg.isOn() then tg.off() end end)
        end
        -- tắt nốt các cờ _G dạng true/false còn sót (trừ cờ nội bộ của hub)
        pcall(function()
            for k, v in pairs(_G) do
                if v == true and type(k) == "string" and not k:find("^MinhHub") and not k:find("^MH") then
                    _G[k] = false
                end
            end
        end)
        task.wait(0.4)  -- cho các luồng kịp thấy cờ đã tắt
        -- dừng mọi vòng lặp MHSpawn + cho phép chạy lại script ngay (không cần rejoin)
        _G.MHGen = (_G.MHGen or 0) + 1
        _G.MinhHubAlive = nil
        _G.MinhHubReady = false
        _G.MinhHubMenuGui = nil
        pcall(function()
            local sc = mainFrame:FindFirstChild("MenuScale")
            if sc then
                local t = TweenService:Create(sc, TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {Scale = 0.85})
                t:Play()
                t.Completed:Wait()
            end
        end)
        pcall(function() screenGui:Destroy() end)
    end)
end

-- NOCLIP LOGIC
RunService.Stepped:Connect(function()
    if autoFarmEnabled or autoFarmMaterialEnabled or _G.AutoUnlockSeaBusy or autoChestEnabled or _G.FruitPickupBusy or _G.PirateRaidBusy or _G.EliteHunter or _G.TyrantFarm or _G.TyrantSummon or (Q.SUB and Q.SUB.force) or (_G.__FlyN or 0) > 0 or _G.BuyMeleeActive == true then
        local character = LocalPlayer.Character
        if character then
            local nc = Q.NC
            if not nc then nc = { parts = {}, at = 0 }; Q.NC = nc end
            -- chỉ quét lại danh sách part mỗi 0.75s (trước đây quét mỗi khung hình -> giật)
            if nc.char ~= character or tick() - nc.at > 0.75 then
                nc.char, nc.at, nc.parts = character, tick(), {}
                for _, part in ipairs(character:GetDescendants()) do
                    if part:IsA("BasePart") then nc.parts[#nc.parts + 1] = part end
                end
            end
            for _, part in ipairs(nc.parts) do
                if part.Parent and part.CanCollide then part.CanCollide = false end
            end
            local root = character:FindFirstChild("HumanoidRootPart")
            if root then
                root.AssemblyLinearVelocity = Vector3.zero
                root.AssemblyAngularVelocity = Vector3.zero
            end
        end
    end
end)

local function AutoHaki()
    local character = LocalPlayer.Character
    if character and not character:FindFirstChild("HasBuso") then
        local remotes = ReplicatedStorage:FindFirstChild("Remotes")
        local commF = remotes and remotes:FindFirstChild("CommF_")
        if commF then
            pcall(function()
                commF:InvokeServer("Buso")
            end)
        end
    end
end

-- =========================================================
-- AUTO OBSERVATION HAKI / INSTINCT
-- PC: phím E. Giữ một lần nhấn cho tới khi UI xác nhận bật,
-- tránh spam E làm Haki bật/tắt liên tục.
-- =========================================================
-- FIX: bản cũ phụ thuộc vào ScreenGui.ImageLabel để biết Haki đã bật chưa. Nếu UI này không đúng
-- với bản game hiện tại thì script tưởng "chưa bật" và cứ nhấn E mỗi 2 giây -> phím E là nút BẬT/TẮT
-- nên Haki bật rồi tắt liên tục. Giờ: gửi lệnh "Ken = true" (chỉ BẬT, không toggle) và nhớ trạng thái
-- theo từng nhân vật; chỉ dùng phím E tối đa 1 lần / lần hồi sinh nếu game không có remote CommE.
-- ---------------------------------------------------------
-- QUÉT TRẠNG THÁI HAKI QUAN SÁT: kiểm tra nhiều dấu hiệu (không chỉ 1 UI cố định)
--   1) UI cũ: PlayerGui.ScreenGui.ImageLabel đang hiện
--   2) Nhân vật có child / attribute tên Ken, Observation, Instinct...
--   3) PlayerGui có GUI đang hiện với tên Ken / Observation / Instinct...
-- ---------------------------------------------------------
Q.OBS_NAMES = {
    ken = true, kenactive = true, kenon = true, kenicon = true, kenhaki = true,
    observation = true, observationhaki = true, observationactive = true,
    instinct = true, instincthaki = true,
}
function Q.obsNameHit(n)
    local k = (tostring(n):lower():gsub("[%s_%-]", ""))
    return Q.OBS_NAMES[k] == true
end

Q.obsGuiCache = { at = 0, hit = nil }

function Q.scanObservation()
    -- Ưu tiên "dấu hiệu đã học" (tự hiệu chuẩn) -> chính xác theo đúng bản game đang chơi
    local learned, lwhy = Q.obsLearnedActive()
    if learned ~= nil then return learned, lwhy end

    local char = LocalPlayer.Character
    if char then
        for _, v in ipairs(char:GetChildren()) do
            if Q.obsNameHit(v.Name) then return true, "Character." .. v.Name end
        end
        local function checkAttrs(inst, label)
            local okA, attrs = pcall(function() return inst:GetAttributes() end)
            if okA and attrs then
                for k, val in pairs(attrs) do
                    if Q.obsNameHit(k) and val ~= false and val ~= 0 and val ~= nil then
                        return true, label .. " attr " .. tostring(k)
                    end
                end
            end
        end
        local r, why = checkAttrs(char, "Character")
        if r then return true, why end
        local hum = char:FindFirstChildOfClass("Humanoid")
        if hum then
            r, why = checkAttrs(hum, "Humanoid")
            if r then return true, why end
        end
    end

    local pg = LocalPlayer:FindFirstChildOfClass("PlayerGui")
    if pg then
        -- UI cũ
        local sg = pg:FindFirstChild("ScreenGui")
        local ind = sg and sg:FindFirstChild("ImageLabel")
        if ind and ind.Visible ~= false then return true, "PlayerGui.ScreenGui.ImageLabel" end

        -- quét toàn bộ PlayerGui (cache 1.5s cho nhẹ)
        if tick() - Q.obsGuiCache.at > 1.5 then
            Q.obsGuiCache.at = tick()
            Q.obsGuiCache.hit = nil
            for _, v in ipairs(pg:GetDescendants()) do
                if v:IsA("GuiObject") and Q.obsNameHit(v.Name) and Q.submergedGuiVisible(v, pg) then
                    Q.obsGuiCache.hit = v:GetFullName()
                    break
                end
            end
        end
        if Q.obsGuiCache.hit then return true, Q.obsGuiCache.hit end
    end
    return false, "không thấy dấu hiệu nào"
end

local function isObservationActive()
    local on = Q.scanObservation()
    return on
end

-- Gọi tay trong executor: _G.CheckObservation() -> in kết quả quét + các GUI nghi ngờ
_G.CheckObservation = function()
    Q.obsGuiCache.at = 0
    local on, why = Q.scanObservation()
    print("[Observation] Hiệu chuẩn:", Q.OBS.result)
    print(("[Observation] %s | %s | autoObservation=%s | CommE=%s"):format(
        on and "ĐÃ BẬT" or "CHƯA BẬT", tostring(why), tostring(autoObservationEnabled),
        tostring(ReplicatedStorage:FindFirstChild("Remotes") and ReplicatedStorage.Remotes:FindFirstChild("CommE") ~= nil)))
    local pg = LocalPlayer:FindFirstChildOfClass("PlayerGui")
    if pg then
        for _, v in ipairs(pg:GetDescendants()) do
            if v:IsA("GuiObject") then
                local n = v.Name:lower()
                if (n:find("ken") or n:find("observ") or n:find("instinct")) and Q.submergedGuiVisible(v, pg) then
                    print("   GUI nghi ngờ:", v:GetFullName())
                end
            end
        end
    end
    return on
end

local function pressEOnce()
    if okVIM and VirtualInputManager then
        pcall(function()
            VirtualInputManager:SendKeyEvent(true, Enum.KeyCode.E, false, game)
            task.wait(0.1)
            VirtualInputManager:SendKeyEvent(false, Enum.KeyCode.E, false, game)
        end)
    elseif okVU and VirtualUser then
        pcall(function()
            VirtualUser:CaptureController()
            VirtualUser:SetKeyDown("0x65")
            task.wait(0.1)
            VirtualUser:SetKeyUp("0x65")
        end)
    end
end

-- =========================================================
-- TỰ HỌC DẤU HIỆU "HAKI QUAN SÁT ĐANG BẬT"
-- Script chụp ảnh nhanh (GUI đang hiện + vật thể/attribute trên nhân vật) khi
-- Haki TẮT và khi BẬT, rồi lấy phần khác nhau làm "chữ ký". Sau đó chỉ cần so
-- chữ ký là biết Haki đang bật hay không, không phụ thuộc tên UI cố định.
--   Bước A: gửi CommE "Ken", true  -> có gì mới xuất hiện không?
--   Bước B: gửi CommE "Ken", false -> có gì biến mất không? (rồi bật lại)
--   Bước C: nhấn phím E            -> có gì thay đổi không?
-- =========================================================
Q.OBS = { sig = nil, calibrated = false, calibrating = false, lastCal = 0,
          snapAt = 0, snapHits = 0, result = "Chưa hiệu chuẩn", via = nil, method = nil, lastAction = nil }

function Q.obsSnapshot()
    local set = {}
    local char = LocalPlayer.Character
    if char then
        for _, v in ipairs(char:GetDescendants()) do
            set["C:" .. v.ClassName .. ":" .. v.Name] = true
        end
        local okA, attrs = pcall(function() return char:GetAttributes() end)
        if okA then for k, val in pairs(attrs) do set["CA:" .. k .. "=" .. tostring(val)] = true end end
        local hum = char:FindFirstChildOfClass("Humanoid")
        if hum then
            local okH, ha = pcall(function() return hum:GetAttributes() end)
            if okH then for k, val in pairs(ha) do set["HA:" .. k .. "=" .. tostring(val)] = true end end
        end
    end
    local pg = LocalPlayer:FindFirstChildOfClass("PlayerGui")
    if pg then
        for _, v in ipairs(pg:GetDescendants()) do
            if v:IsA("GuiObject") and Q.submergedGuiVisible(v, pg) then
                set["G:" .. v:GetFullName()] = true
            end
        end
    end
    return set
end

-- Chụp 2 lần cách 0.4s: trả về (tập ổn định, hợp 2 lần chụp)
function Q.obsStable()
    local a = Q.obsSnapshot()
    task.wait(0.4)
    local b = Q.obsSnapshot()
    local stable, union = {}, {}
    for k in pairs(a) do union[k] = true; if b[k] then stable[k] = true end end
    for k in pairs(b) do union[k] = true end
    return stable, union
end

-- Các key có trong `stable` nhưng không có trong `unionBefore`
function Q.obsAdded(stable, unionBefore)
    local list = {}
    for k in pairs(stable) do if not unionBefore[k] then table.insert(list, k) end end
    return list
end

function Q.obsPickSig(list)
    table.sort(list, function(x, y)
        local function score(k)
            local l = string.lower(k)
            if l:find("ken", 1, true) or l:find("observ", 1, true) or l:find("haki", 1, true) or l:find("instinct", 1, true) then return 0 end
            return 1
        end
        local sx, sy = score(x), score(y)
        if sx ~= sy then return sx < sy end
        return x < y
    end)
    local out = {}
    for i = 1, math.min(#list, 40) do out[i] = list[i] end
    return out
end

-- Dùng chữ ký đã học: true / false, hoặc nil nếu chưa học được
function Q.obsLearnedActive()
    local sig = Q.OBS.sig
    if not sig or #sig == 0 then return nil end
    if tick() - Q.OBS.snapAt > 1.5 then
        Q.OBS.snapAt = tick()
        local snap = Q.obsSnapshot()
        local hits = 0
        for _, k in ipairs(sig) do if snap[k] then hits = hits + 1 end end
        Q.OBS.snapHits = hits
    end
    local need = math.max(1, math.ceil(#sig * 0.6))
    return Q.OBS.snapHits >= need, ("dấu hiệu đã học %d/%d"):format(Q.OBS.snapHits, #sig)
end

function Q.obsHits(sig, set)
    local hits = 0
    for _, k in ipairs(sig) do if set[k] then hits = hits + 1 end end
    return hits, math.max(1, math.ceil(#sig * 0.6))
end

function Q.obsCalibrate()
    if Q.OBS.calibrating then return end
    Q.OBS.calibrating = true
    Q.OBS.lastCal = tick()
    Q.OBS.method = nil
    Q.OBS.sig = nil
    Q.OBS.result = "Đang học dấu hiệu Haki..."
    local remotes = ReplicatedStorage:FindFirstChild("Remotes")
    local commE = remotes and remotes:FindFirstChild("CommE")
    local function fire(v)
        if commE then pcall(function() commE:FireServer("Ken", v) end) end
    end
    local function settle() task.wait(1.3) end

    -- Kiểm chứng: dùng `toggleOff()` thì chữ ký phải biến mất, dùng `toggleOn()` thì phải hiện lại.
    local function validate(sig, toggleOff, toggleOn)
        toggleOff(); settle()
        local sOff = Q.obsStable()
        local h1, need = Q.obsHits(sig, sOff)
        toggleOn(); settle()
        local sOn = Q.obsStable()
        local h2 = Q.obsHits(sig, sOn)
        return h1 < need and h2 >= need
    end

    local ok, err = pcall(function()
        local sPrev, uPrev = Q.obsStable()

        -- ===== Phương pháp 1: remote CommE "Ken" =====
        if commE then
            fire(true); settle()
            local s1, u1 = Q.obsStable()
            local added = Q.obsAdded(s1, uPrev)
            if #added > 0 then
                local sig = Q.obsPickSig(added)
                if validate(sig, function() fire(false) end, function() fire(true) end) then
                    Q.OBS.sig, Q.OBS.method = sig, "remote"
                    return
                end
            else
                fire(false); settle()
                local s2, u2 = Q.obsStable()
                local removed = Q.obsAdded(s1, u2)
                if #removed > 0 then
                    local sig = Q.obsPickSig(removed)
                    -- đang TẮT: bật lại và kiểm chứng
                    fire(true); settle()
                    local s3 = Q.obsStable()
                    local h, need = Q.obsHits(sig, s3)
                    if h >= need and validate(sig, function() fire(false) end, function() fire(true) end) then
                        Q.OBS.sig, Q.OBS.method = sig, "remote"
                        return
                    end
                end
                fire(true); settle()
            end
            sPrev, uPrev = Q.obsStable()
        end

        -- ===== Phương pháp 2: phím E (nút bật/tắt) =====
        pressEOnce(); settle()
        local s4, u4 = Q.obsStable()
        local addedE = Q.obsAdded(s4, uPrev)
        local removedE = Q.obsAdded(sPrev, u4)
        if #addedE > 0 and #addedE >= #removedE then
            local sig = Q.obsPickSig(addedE)       -- vừa BẬT
            if validate(sig, pressEOnce, pressEOnce) then
                Q.OBS.sig, Q.OBS.method = sig, "E"
                return
            end
        elseif #removedE > 0 then
            local sig = Q.obsPickSig(removedE)     -- vừa TẮT -> bật lại
            pressEOnce(); settle()
            local s5 = Q.obsStable()
            local h, need = Q.obsHits(sig, s5)
            if h >= need and validate(sig, pressEOnce, pressEOnce) then
                Q.OBS.sig, Q.OBS.method = sig, "E"
                return
            end
        end
    end)

    Q.OBS.calibrating = false
    if Q.OBS.sig and #Q.OBS.sig > 0 then
        Q.OBS.calibrated = true
        Q.OBS.result = ("Đã học %d dấu hiệu, bật bằng: %s (đã kiểm chứng)"):format(#Q.OBS.sig, tostring(Q.OBS.method))
        print("[Observation] " .. Q.OBS.result)
        for i = 1, math.min(#Q.OBS.sig, 8) do print("   dấu hiệu:", Q.OBS.sig[i]) end
    else
        Q.OBS.calibrated = false
        Q.OBS.result = "Không học được dấu hiệu (có thể chưa mở khoá Haki quan sát?), thử lại sau 60s"
        warn("[Observation] " .. Q.OBS.result .. (ok and "" or (" | lỗi: " .. tostring(err))))
    end
end

-- Gọi tay: học lại dấu hiệu (nên chạy khi đang đứng yên, không combat)
_G.CalibrateObservation = function()
    Q.OBS.sig, Q.OBS.calibrated, Q.OBS.snapAt, Q.OBS.method = nil, false, 0, nil
    _G.MHSpawn(Q.obsCalibrate)
end

-- Một lượt cố bật Haki, chạy nền (không chặn vòng lặp chính)
function Q.observationAttempt(char)
    local st = observationState
    st.attempts = (st.attempts or 0) + 1
    local method = Q.OBS.method
    local remotes = ReplicatedStorage:FindFirstChild("Remotes")
    local commE = remotes and remotes:FindFirstChild("CommE")

    if method == "E" then
        -- Đã xác nhận phím E có tác dụng và quét được trạng thái -> an toàn để nhấn khi đang TẮT
        Q.OBS.lastAction = "Nhấn phím E (lần " .. st.attempts .. ")"
        pressEOnce()
        task.wait(1.2)
        if LocalPlayer.Character == char then st.on = Q.scanObservation() end
        return
    end

    -- method == "remote" hoặc chưa học được: remote chỉ-BẬT, gửi lại nhiều lần không làm tắt
    if commE then
        Q.OBS.lastAction = "Gửi CommE Ken=true (lần " .. st.attempts .. ")"
        pcall(function() commE:FireServer("Ken", true) end)
        task.wait(0.8)
        if LocalPlayer.Character == char and Q.scanObservation() then st.on = true return end
    end

    -- Chưa học được gì: nhấn E tối đa 1 lần / lần hồi sinh (E là nút bật/tắt)
    if method == nil and not st.pressedE and (st.attempts >= 3 or not commE) then
        st.pressedE = true
        Q.OBS.lastAction = "Nhấn phím E 1 lần (chưa học được dấu hiệu)"
        pressEOnce()
        task.wait(1.0)
    end
end

ensureObservation = function()
    local char = LocalPlayer.Character
    if not char or not char:FindFirstChildOfClass("Humanoid") then return false end

    local st = observationState
    if st.char ~= char then -- nhân vật mới (hồi sinh) -> Haki đã mất, reset trạng thái
        st.char, st.on, st.lastTry, st.tries = char, false, 0, 0
        st.attempts, st.pressedE, st.busy = 0, false, false
    end

    -- Lần đầu (hoặc học lại): tự học dấu hiệu "Haki đang bật" trước
    if not Q.OBS.calibrated and not Q.OBS.calibrating and tick() - Q.OBS.lastCal > 60 then
        _G.MHSpawn(Q.obsCalibrate)
    end
    if Q.OBS.calibrating then return false end

    -- QUÉT: Haki đã bật chưa?
    local active = Q.scanObservation()
    if active then
        st.on = true
        return true
    end
    st.on = false

    -- Chưa bật -> thử bật (cách nhau 3s, mỗi lần chạy nền)
    if st.busy or tick() - st.lastTry < 3 then return false end
    st.lastTry = tick()
    st.busy = true
    _G.MHSpawn(function()
        pcall(Q.observationAttempt, char)
        st.busy = false
    end)
    return false
end

LocalPlayer.CharacterAdded:Connect(function()
    observationState.lastTry = 0
    task.delay(1.5, function()
        if autoObservationEnabled then
            pcall(ensureObservation)
        end
    end)
end)

_G.MHSpawn(function()
    task.wait(1)
    while true do
        task.wait(0.75)
        pcall(function()
            -- Giới hạn tần suất gọi remote / bấm phím để server không kick vì spam
            local nowT = tick()
            Q.LIMIT = Q.LIMIT or { haki = 0, v3 = 0, v4 = 0 }

            if autoHakiEnabled and nowT - Q.LIMIT.haki >= 3 then
                Q.LIMIT.haki = nowT
                AutoHaki()
            end

            if autoObservationEnabled then
                ensureObservation()
            end

            if autoRaceV3Enabled and nowT - Q.LIMIT.v3 >= 5 then
                Q.LIMIT.v3 = nowT
                local commF = ReplicatedStorage:FindFirstChild("Remotes") and ReplicatedStorage.Remotes:FindFirstChild("CommF_")
                if commF then commF:InvokeServer("ActivateAbility") end
                if okVIM and VirtualInputManager then
                    VirtualInputManager:SendKeyEvent(true, Enum.KeyCode.T, false, game)
                    task.wait(0.05)
                    VirtualInputManager:SendKeyEvent(false, Enum.KeyCode.T, false, game)
                end
            end

            if autoRaceV4Enabled and okVIM and VirtualInputManager and nowT - Q.LIMIT.v4 >= 5 then
                Q.LIMIT.v4 = nowT
                VirtualInputManager:SendKeyEvent(true, Enum.KeyCode.Y, false, game)
                task.wait(0.05)
                VirtualInputManager:SendKeyEvent(false, Enum.KeyCode.Y, false, game)
            end
        end)
    end
end)

-- HÀM BAY THẲNG DÙNG CHUNG (Auto Pickup Fruit + Auto Random Fruit)
-- Mỗi frame (Heartbeat) tự tính vị trí kế tiếp trên ĐƯỜNG THẲNG tới đích rồi đặt CFrame và xoá vận tốc.
-- Không dùng Tween nên không bị trọng lực / Humanoid kéo lệch, tốc độ đều, bám theo mục tiêu nếu nó di chuyển.
-- getTarget(): trả về Vector3 đích (nil = dừng).  keepGoing(): trả false để dừng ngay.
-- Trả về true nếu đã tới nơi (cách đích <= arriveDist).
_G.FlyStraight = function(getTarget, speed, keepGoing, arriveDist)
    local char = LocalPlayer.Character
    local hrp  = char and char:FindFirstChild("HumanoidRootPart")
    local hum  = char and char:FindFirstChildOfClass("Humanoid")
    if not hrp or not hum or hum.Health <= 0 then return false end

    -- Auto Pickup Fruit / Pirate Raid also pass through the shared Third Sea portal router.
    if Q and Q.ThirdSeaPortals and not _G.__MHThirdSeaPortalBypass then
        local okTarget, targetPos = pcall(getTarget)
        if okTarget and typeof(targetPos) == "Vector3" then
            local okPlan, plan = pcall(function()
                return Q.ThirdSeaPortals.makePlan(hrp.Position, targetPos)
            end)
            if okPlan and plan then
                stopAllFlying()
                return Q.ThirdSeaPortals.execute(hrp, CFrame.new(targetPos), speed, function()
                    if keepGoing and not keepGoing() then return false end
                    local c = LocalPlayer.Character
                    local r = c and c:FindFirstChild("HumanoidRootPart")
                    local h = c and c:FindFirstChildOfClass("Humanoid")
                    return r ~= nil and h ~= nil and h.Health > 0
                end, plan)
            end
        end
    end

    stopAllFlying() -- huỷ mọi Tween đang điều khiển nhân vật
    local pos = hrp.Position
    local t0 = tick()
    local arrived = false

    local ok = pcall(function()
        while (not keepGoing or keepGoing()) and tick() - t0 < 90 do
            local dt = RunService.Heartbeat:Wait()
            local c = LocalPlayer.Character
            local r = c and c:FindFirstChild("HumanoidRootPart")
            local h = c and c:FindFirstChildOfClass("Humanoid")
            if not r or not h or h.Health <= 0 then return end

            local target = getTarget()
            if not target then return end

            -- server kéo nhân vật lại xa > 40 studs -> lấy vị trí thật làm gốc rồi bay tiếp
            if (r.Position - pos).Magnitude > 40 then pos = r.Position end

            local delta = target - pos
            local dist = delta.Magnitude
            if dist <= (arriveDist or 3) then arrived = true; return end

            pos = pos + delta.Unit * math.min(dist, speed * dt)
            local flat = Vector3.new(delta.X, 0, delta.Z)
            local look = flat.Magnitude > 0.1 and (pos + flat.Unit) or (pos + r.CFrame.LookVector)
            r.CFrame = CFrame.new(pos, look)
            r.AssemblyLinearVelocity  = Vector3.zero
            r.AssemblyAngularVelocity = Vector3.zero
            for _, part in ipairs(c:GetChildren()) do
                if part:IsA("BasePart") then part.CanCollide = false end
            end
        end
    end)

    pcall(function()
        local r = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
        if r then r.AssemblyLinearVelocity = Vector3.zero end
    end)
    return ok and arrived
end

-- LOGIC AUTO RANDOM FRUIT v3 (ZIOLES' GACHA BOX - SEA 1/2/3)
-- Luồng giống đúng ảnh bạn gửi: bay tới Zioles -> hộp thoại "Random Fruit" -> cửa sổ "Zioles' Gacha Box" -> nút giá tiền.
-- Các lỗi đã sửa so với v2:
-- 1) Bấm nút trúng vị trí: v2 luôn cộng thêm GuiInset nên bấm lệch xuống dưới, dễ bấm nhầm nút "Nevermind". Giờ chỉ cộng
--    khi ScreenGui không IgnoreGuiInset; ưu tiên kích hoạt thẳng sự kiện của nút (getconnections/firesignal), chuột ảo chỉ là dự phòng.
-- 2) Mọi lời gọi remote đều có timeout: InvokeServer có thể treo vĩnh viễn làm đứng cả vòng lặp mua.
-- 3) Tìm NPC theo tên Model, DisplayName của Humanoid và chữ trên bảng tên ("Blox Fruit Gacha"/"Zioles"); nếu chưa thấy
--    (NPC chưa tải) thì bay tới khu vực dự phòng của từng Sea rồi tìm lại.
-- 4) Bay tới NPC bằng bay thẳng từng frame (ổn định, không dùng Tween).
-- 5) Báo rõ trên tab Gacha: đang ở bước nào, nút nào đang hiện, lời thoại của NPC (vd. chưa đủ 2 giờ / chưa đủ level).
_G.MHSpawn(function()
    local RF_DEBUG             = true
    local RF_COOLDOWN          = 7200 + 30
    local RF_RETRY             = 15
    local RF_RETRY_UNCONFIRMED = 60
    local RF_CALL_TIMEOUT      = 4

    -- Điểm tới dự phòng khi chưa thấy NPC (khu vực của NPC theo từng Sea; gần đúng)
    local NPC_AREA = {
        [1] = Vector3.new(-690.3, 15.1, 1582.2),     -- Middle Town (Zioles chuyển về đây từ Update 30)
        [2] = Vector3.new(-379.6, 73.0, 297.4),      -- Café
        [3] = Vector3.new(-12471.2, 374.9, -7551.7), -- Mansion
    }
    local seaIndex = World1 and 1 or (World2 and 2 or 3)

    local nextBuyAt  = 0
    local wasEnabled = false
    _G.RandomFruitStatus = "Disabled"

    local function setStatus(...)
        local parts = {}
        for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
        local txt = table.concat(parts, " ")
        if txt ~= _G.RandomFruitStatus then
            _G.RandomFruitStatus = txt
            if RF_DEBUG then print("[RandomFruit]", txt) end
        end
    end

    local function describe(v)
        if type(v) == "table" then
            local parts = {}
            for k, val in pairs(v) do parts[#parts + 1] = tostring(k) .. "=" .. tostring(val) end
            return "{" .. table.concat(parts, ", ") .. "}"
        end
        return tostring(v)
    end

    -- InvokeServer có timeout. Trả về: ok, kết quả | lý do lỗi
    local function invoke(remote, ...)
        local args = table.pack(...)
        local done, ok, res = false, false, nil
        _G.MHSpawn(function()
            ok, res = pcall(function() return remote:InvokeServer(table.unpack(args, 1, args.n)) end)
            done = true
        end)
        local t0 = tick()
        while not done and tick() - t0 < RF_CALL_TIMEOUT do task.wait(0.02) end
        if not done then return false, "timeout " .. RF_CALL_TIMEOUT .. "s (server không trả lời)" end
        return ok, res
    end

    local function getCommF()
        local remotes = ReplicatedStorage:FindFirstChild("Remotes")
        local commF = remotes and remotes:FindFirstChild("CommF_")
        if commF and commF:IsA("RemoteFunction") then return commF end
        return nil
    end

    local function getBeli()
        local data = LocalPlayer:FindFirstChild("Data")
        local beli = data and data:FindFirstChild("Beli")
        return beli and tonumber(beli.Value) or nil
    end

    -- Dùng chung với Auto Store Fruit
    _G.IsFruitTool = function(tool)
        if not tool or not tool:IsA("Tool") then return false end
        if tool.ToolTip == "Blox Fruit" then return true end
        if tool:FindFirstChild("Fruit") ~= nil then return true end
        if tool:GetAttribute("Fruit") ~= nil or tool:GetAttribute("OriginalName") ~= nil then return true end
        return string.find(string.lower(tool.Name), "fruit", 1, true) ~= nil
    end

    local function snapshotFruitTools()
        local snap = {}
        local function scan(container)
            if not container then return end
            for _, tool in ipairs(container:GetChildren()) do
                if _G.IsFruitTool(tool) then snap[tool.Name] = (snap[tool.Name] or 0) + 1 end
            end
        end
        scan(LocalPlayer:FindFirstChild("Backpack"))
        scan(LocalPlayer.Character)
        return snap
    end

    local function purchaseConfirmed(beliBefore, snapBefore)
        local beliNow = getBeli()
        if beliBefore and beliNow and beliNow < beliBefore then
            return true, "Beli giảm " .. tostring(beliBefore - beliNow)
        end
        for name, n in pairs(snapshotFruitTools()) do
            if n > (snapBefore[name] or 0) then return true, "Nhận fruits: " .. name end
        end
        return false
    end

    local function waitConfirm(beliBefore, snapBefore, seconds)
        local deadline = tick() + seconds
        repeat
            local ok, why = purchaseConfirmed(beliBefore, snapBefore)
            if ok then return true, why end
            task.wait(0.03)
        until tick() >= deadline
        return false
    end

    -- ===== CÁCH 1: REMOTE (không cần bay) =====
    local function tryRemote()
        local beliBefore, snapBefore = getBeli(), snapshotFruitTools()
        local notes = {}

        local commF = getCommF()
        if commF then
            local okC, resC = invoke(commF, "Cousin", "Check")
            notes[#notes + 1] = "Check=" .. (okC and describe(resC) or "lỗi")
            local okB, resB = invoke(commF, "Cousin", "Buy")
            notes[#notes + 1] = "Buy=" .. (okB and describe(resB) or tostring(resB))
            setStatus("Remote:", table.concat(notes, " | "))
            local ok, why = waitConfirm(beliBefore, snapBefore, 1.5)
            if ok then return "success", why end
        else
            notes[#notes + 1] = "không thấy CommF_"
        end

        -- Remote Net mới (nếu game có): RF/GachaNetworkRF, hộp mặc định của Zioles
        local net = ReplicatedStorage:FindFirstChild("Modules")
        net = net and net:FindFirstChild("Net")
        local gachaRF = net and net:FindFirstChild("RF/GachaNetworkRF")
        if gachaRF then
            local okN, resN = invoke(gachaRF, {Context = "Purchase", BoxName = "ZiolesGacha"})
            notes[#notes + 1] = "Net=" .. (okN and describe(resN) or tostring(resN))
            setStatus("Remote:", table.concat(notes, " | "))
            local ok, why = waitConfirm(beliBefore, snapBefore, 1.5)
            if ok then return "success", why end
        end

        return "fail", table.concat(notes, " | ")
    end

    -- ===== CÁCH 2: GIAO DIỆN =====
    local function guiVisible(obj, pg)
        local g = obj
        while g and g ~= pg do
            if g:IsA("GuiObject") and not g.Visible then return false end
            if g:IsA("ScreenGui") and not g.Enabled then return false end
            g = g.Parent
        end
        return true
    end

    local function textOf(obj)
        local t = ""
        pcall(function()
            if obj:IsA("TextButton") or obj:IsA("TextLabel") then t = obj.Text end
            for _, d in ipairs(obj:GetDescendants()) do
                if d:IsA("TextLabel") or d:IsA("TextButton") then t = t .. " " .. d.Text end
            end
        end)
        return (string.gsub(string.lower(t), "<[^>]->", "")) -- bỏ thẻ rich text
    end

    -- Cache nút giao diện: PlayerGui có thể chứa hàng nghìn descendant, không quét lại toàn bộ mỗi vòng.
    local buttonCache = {}
    local cachedPlayerGui = nil
    local buttonAddedConn, buttonRemovingConn

    local function isClickButton(obj)
        return obj and (obj:IsA("TextButton") or obj:IsA("ImageButton"))
    end

    local function visibleButtons()
        local pg = LocalPlayer:FindFirstChild("PlayerGui")
        if not pg then return {} end

        if pg ~= cachedPlayerGui then
            pcall(function() if buttonAddedConn then buttonAddedConn:Disconnect() end end)
            pcall(function() if buttonRemovingConn then buttonRemovingConn:Disconnect() end end)
            cachedPlayerGui = pg
            buttonCache = {}
            for _, d in ipairs(pg:GetDescendants()) do
                if isClickButton(d) then buttonCache[d] = true end
            end
            buttonAddedConn = pg.DescendantAdded:Connect(function(d)
                if isClickButton(d) then buttonCache[d] = true end
            end)
            buttonRemovingConn = pg.DescendantRemoving:Connect(function(d)
                if isClickButton(d) then buttonCache[d] = nil end
            end)
        end

        local out = {}
        for b in pairs(buttonCache) do
            if b.Parent and guiVisible(b, pg) and b.AbsoluteSize.X > 4 and b.AbsoluteSize.Y > 4 then
                out[#out + 1] = b
            end
        end
        return out
    end

    local function findButton(pred)
        for _, b in ipairs(visibleButtons()) do
            if pred(b) then return b end
        end
        return nil
    end

    -- Bấm nút. Cách A: kích hoạt trực tiếp sự kiện. Cách B: chuột ảo (có tính đúng GuiInset).
    local function clickButton(btn)
        local fired = false
        if typeof(getconnections) == "function" then
            -- chỉ dùng sự kiện ĐẦU TIÊN có handler: bấm 2 sự kiện cùng lúc có thể gọi mua 2 lần
            for _, sig in ipairs({"Activated", "MouseButton1Click", "MouseButton1Down"}) do
                local okS, conns = pcall(function() return getconnections(btn[sig]) end)
                if okS and conns and #conns > 0 then
                    for _, c in ipairs(conns) do pcall(function() c:Fire() end) end
                    fired = true
                    break
                end
            end
        end
        if not fired and typeof(firesignal) == "function" then
            fired = pcall(function() firesignal(btn.Activated) end)
            if not fired then fired = pcall(function() firesignal(btn.MouseButton1Click) end) end
        end
        if fired then return "event" end

        local ok = pcall(function()
            local vim = game:GetService("VirtualInputManager")
            local sg = btn:FindFirstAncestorOfClass("ScreenGui")
            local insetY = (sg and sg.IgnoreGuiInset) and 0 or game:GetService("GuiService"):GetGuiInset().Y
            local pos = btn.AbsolutePosition + btn.AbsoluteSize / 2
            vim:SendMouseMoveEvent(pos.X, pos.Y + insetY, game)
            task.wait(0.05)
            vim:SendMouseButtonEvent(pos.X, pos.Y + insetY, 0, true, game, 0)
            task.wait(0.06)
            vim:SendMouseButtonEvent(pos.X, pos.Y + insetY, 0, false, game, 0)
        end)
        return ok and "mouse" or nil
    end

    local function isPurchaseButton(b, cachedText)
        if string.lower(b.Name) == "purchasebutton" then return true end
        local t = cachedText or textOf(b)
        return string.match(t, "^%s*%$%s*[%d,%.]+%s*$") ~= nil -- "$444,850"
    end

    local function isRandomOption(b, cachedText)
        local t = cachedText or textOf(b)
        if string.find(t, "nevermind", 1, true) or string.find(t, "never mind", 1, true) then return false end
        return string.find(t, "random", 1, true) ~= nil or string.find(t, "gacha", 1, true) ~= nil
            or string.find(t, "ngẫu nhiên", 1, true) ~= nil or string.find(t, "ngau nhien", 1, true) ~= nil
    end

    -- Quét danh sách nút cache đúng một lần mỗi vòng; luôn ưu tiên nút mua nếu nó đã xuất hiện.
    local function findRandomFlowButtons()
        local purchase, option = nil, nil
        for _, b in ipairs(visibleButtons()) do
            local t = textOf(b)
            if isPurchaseButton(b, t) then
                purchase = b
                break
            elseif not option and isRandomOption(b, t) then
                option = b
            end
        end
        return purchase, option
    end

    local function isCloseButton(b)
        local n = string.lower(b.Name)
        if n == "close" or n == "closebutton" or n == "exitbutton" or n == "x" then return true end
        local t = textOf(b)
        return string.match(t, "^%s*[x×✕✖]%s*$") ~= nil
    end

    -- Lời thoại NPC đang hiện (để báo lý do khi không có nút Random Fruit)
    local function dialogueText()
        local pg = LocalPlayer:FindFirstChild("PlayerGui")
        if not pg then return nil end
        for _, d in ipairs(pg:GetDescendants()) do
            if d:IsA("TextLabel") and d.Visible and guiVisible(d, pg) then
                local t = d.Text
                if #t > 25 and (string.find(t, "Zioles", 1, true) or string.find(string.lower(t), "random", 1, true)
                    or string.find(string.lower(t), "hours", 1, true)) then
                    return (string.gsub(t, "<[^>]->", ""))
                end
            end
        end
        return nil
    end

    local function listButtons()
        local names = {}
        for i, b in ipairs(visibleButtons()) do
            local t = textOf(b)
            t = string.gsub(t, "%s+", " ")
            if #t > 0 and #t < 24 then names[#names + 1] = t end
            if #names >= 6 then break end
        end
        return table.concat(names, " / ")
    end

    -- ===== Tìm NPC Zioles =====
    local function npcMatches(model)
        local n = string.lower(model.Name)
        if string.find(n, "gacha", 1, true) or string.find(n, "zioles", 1, true) or string.find(n, "cousin", 1, true) then
            return true
        end
        local hum = model:FindFirstChildOfClass("Humanoid")
        if hum then
            local dn = string.lower(hum.DisplayName or "")
            if string.find(dn, "gacha", 1, true) or string.find(dn, "zioles", 1, true) then return true end
        else
            -- Không có Humanoid và tên không gợi ý NPC thì bỏ qua để tránh quét sâu model không liên quan.
            return false
        end
        for _, d in ipairs(model:GetDescendants()) do
            if d:IsA("TextLabel") then
                local t = string.lower(d.Text)
                if string.find(t, "blox fruit gacha", 1, true) or t == "zioles" then return true end
            end
        end
        return false
    end

    local cachedGachaNPC, cachedGachaAt = nil, 0
    local function findGachaNPC()
        if cachedGachaNPC and cachedGachaNPC.Parent and tick() - cachedGachaAt < 8 then
            return cachedGachaNPC
        end
        cachedGachaNPC = nil
        local function scan(root)
            if not root then return nil end
            for _, d in ipairs(root:GetChildren()) do
                if d:IsA("Model") and not Players:GetPlayerFromCharacter(d) and npcMatches(d) then return d end
            end
            return nil
        end
        local found = scan(workspace:FindFirstChild("NPCs"))
        if found then cachedGachaNPC, cachedGachaAt = found, tick(); return found end
        found = scan(workspace)
        if found then cachedGachaNPC, cachedGachaAt = found, tick(); return found end
        -- quét sâu (chỉ khi cần): mọi Model có Humanoid không thuộc người chơi
        for _, d in ipairs(workspace:GetDescendants()) do
            if d:IsA("Humanoid") then
                local m = d.Parent
                if m and m:IsA("Model") and not Players:GetPlayerFromCharacter(m) and npcMatches(m) then
                    cachedGachaNPC, cachedGachaAt = m, tick()
                    return m
                end
            end
        end
        return nil
    end

    local flyStraight = _G.FlyStraight

    local function tryUI()
        local beliBefore, snapBefore = getBeli(), snapshotFruitTools()
        local result, detail = "fail", "Không mở được Gacha Box"

        _G.FruitPickupBusy = true  -- tạm dừng farm / cất trái trong lúc đi mua
        local okRun, err = pcall(function()
            local function wanted() return autoRandomFruitEnabled end

            -- 1) Tìm NPC (nếu chưa thấy thì bay tới khu vực của Sea rồi tìm lại)
            setStatus("Đang tìm NPC Zioles (Blox Fruit Gacha)...")
            local npc = findGachaNPC()
            if not npc then
                local area = NPC_AREA[seaIndex]
                if area then
                    setStatus("Chưa thấy NPC - bay tới khu vực Zioles (Sea " .. seaIndex .. ")...")
                    flyStraight(function() return area + Vector3.new(0, 25, 0) end, math.max(flySpeed or 190, 700), wanted, 12)
                    for _ = 1, 6 do
                        task.wait(0.1)
                        npc = findGachaNPC()
                        if npc then break end
                    end
                end
            end
            if not npc then detail = "Không thấy NPC Blox Fruit Gacha ở Sea " .. seaIndex; return end

            local function npcPos()
                local okPv, cf = pcall(function() return npc:GetPivot() end)
                return okPv and cf and cf.Position or nil
            end

            -- 2) Bay thẳng tới sát NPC (vào vòng xanh dưới chân NPC thì hội thoại tự mở)
            setStatus("Đang bay tới Zioles...")
            local arrived = flyStraight(function()
                local p = npcPos()
                return p and (p + Vector3.new(3, 0.5, 0)) or nil
            end, math.max(flySpeed or 190, 700), wanted, 2.5)
            if not wanted() then detail = "Đã tắt"; return end
            if not arrived then detail = "Không bay tới được NPC"; return end

            task.wait(0.05)
            for _, d in ipairs(npc:GetDescendants()) do
                if d:IsA("ProximityPrompt") and typeof(fireproximityprompt) == "function" then
                    pcall(fireproximityprompt, d)
                elseif d:IsA("ClickDetector") and typeof(fireclickdetector) == "function" then
                    pcall(fireclickdetector, d)
                end
            end

            -- 3) Hộp thoại -> "Random Fruit" -> nút giá tiền
            local deadline = tick() + 14
            local clickedPurchase, lastOptClick = false, 0
            while tick() < deadline and wanted() do
                local buy, opt = findRandomFlowButtons()
                if buy then
                    setStatus("Bấm nút mua trong Gacha Box (" .. textOf(buy) .. ")...")
                    local how = clickButton(buy)
                    clickedPurchase = how ~= nil
                    break
                end

                if opt and tick() - lastOptClick > 0.3 then
                    setStatus("Chọn 'Random Fruit' trong hội thoại...")
                    clickButton(opt)
                    lastOptClick = tick()
                else
                    -- Đứng sát NPC tiếp để hội thoại kịp mở; giữ nhân vật không bị trôi
                    local p, r = npcPos(), LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
                    if p and r and (r.Position - p).Magnitude > 8 then r.CFrame = CFrame.new(p + Vector3.new(3, 0.5, 0)) end
                end
                task.wait(0.04)
            end

            if not clickedPurchase then
                local talk = dialogueText()
                local btns = listButtons()
                result = "wait"
                detail = "Không thấy nút mua sau 14s."
                    .. (talk and (" Zioles nói: \"" .. string.sub(talk, 1, 90) .. "\"") or "")
                    .. (btns ~= "" and (" Nút đang hiện: " .. btns) or "")
                return
            end

            -- 4) Chờ kết quả (có hoạt ảnh quay hộp)
            local ok, why = waitConfirm(beliBefore, snapBefore, 5)
            if ok then
                result, detail = "success", why
            else
                -- Nút vẫn còn -> bấm lại 1 lần bằng cách còn lại
                local again = findButton(isPurchaseButton)
                if again then
                    task.wait(0.1)
                    clickButton(again)
                    ok, why = waitConfirm(beliBefore, snapBefore, 4.5)
                end
                if ok then result, detail = "success", why
                else result, detail = "unconfirmed", "Đã bấm mua nhưng chưa thấy trái/Beli đổi (cần Lv50+, đủ tiền, cách lần mua trước ≥ 2 giờ)" end
            end

            -- 5) Đóng cửa sổ Gacha Box
            task.wait(0.1)
            local close = findButton(isCloseButton)
            if close then clickButton(close) end
        end)
        _G.FruitPickupBusy = false
        pcall(stopAllFlying)
        pcall(function()
            local c = LocalPlayer.Character
            if c then for _, part in ipairs(c:GetChildren()) do if part:IsA("BasePart") then part.CanCollide = true end end end
        end)

        if not okRun then return "fail", "Lỗi UI: " .. tostring(err) end
        return result, detail
    end

    local function fruitBusy()
        return _G.PirateRaidBusy or _G.BuyMeleeActive == true
            or not Q.SmartController.canRun("fruit")
    end

    while task.wait(0.1) do
        if autoRandomFruitEnabled then
            if not wasEnabled then
                wasEnabled = true
                if tick() < nextBuyAt then
                    setStatus("⏳ Đang cooldown, còn khoảng " .. math.ceil(nextBuyAt - tick()) .. " giây")
                else
                    setStatus("ENABLED - preparing to purchase...")
                end
            end

            if tick() >= nextBuyAt and not fruitBusy() then
                local status, why = tryRemote()
                if status ~= "success" then
                    local s2, why2 = tryUI()
                    if s2 == "success" then status, why = "success", why2
                    elseif s2 == "unconfirmed" then status, why = "unconfirmed", why2
                    elseif s2 == "wait" then status, why = "wait", why2
                    else status, why = "fail", "Remote: " .. tostring(why) .. " | UI: " .. tostring(why2) end
                end

                if status == "success" then
                    nextBuyAt = tick() + RF_COOLDOWN
                    setStatus("✅ Mua thành công (" .. tostring(why) .. "). Lần sau sau ~2 giờ")
                elseif status == "wait" then
                    nextBuyAt = tick() + 600
                    setStatus("⏳ " .. tostring(why) .. " - thử lại sau 10 phút")
                elseif status == "unconfirmed" then
                    nextBuyAt = tick() + RF_RETRY_UNCONFIRMED
                    setStatus("⚠️ Chưa xác nhận: " .. tostring(why) .. " - thử lại sau 5 phút")
                else
                    nextBuyAt = tick() + RF_RETRY
                    setStatus("❌ " .. tostring(why) .. " - thử lại sau " .. RF_RETRY .. "s")
                end
            end
        else
            wasEnabled = false
            _G.RandomFruitStatus = "Disabled"
        end
    end
end)

-- LOGIC AUTO FARM CHEST
_G.MHSpawn(function()
    local CollectionService = game:GetService("CollectionService")
    local attempts   = setmetatable({}, {__mode = "k"})  -- số lần thử mỗi rương
    local blacklist  = setmetatable({}, {__mode = "k"})  -- rương lỗi: bỏ qua tạm thời
    -- SMART CHEST: giữ mục tiêu hiện tại (không đổi qua lại), chấm điểm theo cụm rương,
    -- tránh rương đang có người chơi khác tranh, và ban lũy tiến cho rương lỗi.
    local failCount     = setmetatable({}, {__mode = "k"})
    local currentTarget = nil
    local collectedCnt  = 0
    local noneSince     = nil   -- mốc bắt đầu không còn rương nào (dùng để thoát Underwater City khi hết rương)
    _G.ChestStatus = "Idle"

    local function chestUsable(chest)
        if not chest or not chest.Parent or chest:GetAttribute("IsDisabled") then return false end
        local ban = blacklist[chest]
        return not (ban and tick() < ban)
    end

    while task.wait(0.25) do
        if not autoChestEnabled then
            currentTarget = nil
            _G.ChestStatus = "Disabled"
        end
        if autoChestEnabled and Q.SmartController.canRun("chest") then
            -- Tác vụ ưu tiên cao đang chạy thì chỉ tạm chờ; giữ toggle để tự tiếp tục sau đó.
            pcall(function()
                    local char = LocalPlayer.Character
                    local hrp  = char and char:FindFirstChild("HumanoidRootPart")
                    local hum  = char and char:FindFirstChildOfClass("Humanoid")
                    if not hrp or not hum or hum.Health <= 0 then return end

                    if _G.FruitPickupBusy or _G.PirateRaidBusy then return end -- nhường cho Auto Pickup Fruit / Pirate Raid

                    local function inCursedShip(pos)
                        return World2 and Q.isCursedShipPosition(pos)
                    end

                    -- Auto Farm Chest hoạt động ở bên ngoài Thuyền Ma.
                    -- Nếu đang ở trong thuyền, thoát qua cửa trong trước cả khi tìm rương.
                    -- Dùng một điểm đích ngoài thuyền để bộ điều phối cổng thực hiện đúng quy trình.
                    if inCursedShip(hrp.Position) then
                        local outsideAnchor = Vector3.new(-6500.94, 87.60, -123.19)
                        if Q.enterIfNeeded(hrp, outsideAnchor, "chest") then return end
                        char = LocalPlayer.Character
                        hrp = char and char:FindFirstChild("HumanoidRootPart")
                        if not hrp or inCursedShip(hrp.Position) then return end
                    end

                    -- tìm rương còn dùng được, gần nhất; bỏ qua rương bên trong Thuyền Ma
                    -- để không bị đưa vào lại sau khi vừa thoát ra.
                    local bestChest, bestDist, bestPos
                    local cands = {}
                    for _, chest in ipairs(CollectionService:GetTagged("_ChestTagged")) do
                        if chestUsable(chest) then
                            local ok, cf = pcall(function() return chest:GetPivot() end)
                            if ok and cf and not inCursedShip(cf.Position) then
                                cands[#cands + 1] = {chest = chest, pos = cf.Position,
                                    d = (cf.Position - hrp.Position).Magnitude}
                            end
                        end
                    end

                    -- Giữ mục tiêu cũ nếu vẫn dùng được (tránh đổi hướng liên tục).
                    if currentTarget and chestUsable(currentTarget) then
                        for _, c in ipairs(cands) do
                            if c.chest == currentTarget then
                                bestChest, bestDist, bestPos = c.chest, c.d, c.pos
                                break
                            end
                        end
                    end

                    -- Chọn mục tiêu mới: điểm thấp = tốt (gần, nằm trong cụm nhiều rương, không bị tranh).
                    if not bestChest and #cands > 0 then
                        local others = {}
                        for _, p in ipairs(game:GetService("Players"):GetPlayers()) do
                            if p ~= LocalPlayer and p.Character then
                                local pr = p.Character:FindFirstChild("HumanoidRootPart")
                                if pr then others[#others + 1] = pr.Position end
                            end
                        end
                        local bestScore
                        for _, c in ipairs(cands) do
                            local cluster = 0
                            for _, o in ipairs(cands) do
                                if o ~= c and (o.pos - c.pos).Magnitude <= 200 then cluster += 1 end
                            end
                            local score = c.d - math.min(cluster, 5) * 40
                            for _, op in ipairs(others) do
                                if (op - c.pos).Magnitude <= 80 then score += 300 break end
                            end
                            if not bestScore or score < bestScore then
                                bestScore, bestChest, bestDist, bestPos = score, c.chest, c.d, c.pos
                            end
                        end
                    end
                    currentTarget = bestChest

                    -- Sea 1: đang ở Underwater City → thoát NHANH qua vòng xoáy rồi mới farm chest ngoài.
                    -- Không chờ 1.2s; không để vòng chest khác hủy tween thoát.
                    if Q.inUnderwaterCity(hrp) then
                        local outsideChest = false
                        for _, c in ipairs(cands) do
                            if c.pos and c.pos.X < 50000 then
                                outsideChest = true
                                break
                            end
                        end
                        -- Còn dưới nước mà cần ra ngoài (hết rương dưới nước / có rương ngoài / đích ngoài)
                        if outsideChest or not bestChest or (bestPos and bestPos.X < 50000) then
                            _G.ChestStatus = "Đảo dưới nước — bay NHANH tới vòng xoáy thoát"
                            -- Hủy tween farm chest cũ để không kéo tốc độ chậm
                            if currentMoveTween then pcall(function() currentMoveTween:Cancel() end); currentMoveTween = nil end
                            Q.leaveUnderwaterCity(hrp)
                            return
                        end
                        noneSince = nil
                    else
                        noneSince = nil
                    end

                    if not bestChest then
                        _G.ChestStatus = "No chest available"
                        return
                    end
                    _G.ChestStatus = ("Chest: %d collected, %d left"):format(collectedCnt, #cands)

                    -- Thùng rương ở Thuyền Ma (hoặc ở ngoài thuyền) dùng cùng bộ điều phối cổng.
                    if Q.enterIfNeeded(hrp, bestPos, "chest") then return end

                    -- bay tới rương rồi chạm vào để nhặt
                    flyTo(CFrame.new(bestPos + Vector3.new(0, 3, 0)), nil, function()
                        return autoChestEnabled and Q.SmartController.canRun("chest")
                    end)
                    if not autoChestEnabled then stopAllFlying() return end
                    if not Q.SmartController.canRun("chest") then return end
                    hrp = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
                    if not hrp then return end
                    hrp.CFrame = CFrame.new(bestPos)
                    task.wait(0.35)

                    -- chưa nhặt được sau vài lần thì bỏ qua rương này 60 giây
                    if bestChest.Parent and not bestChest:GetAttribute("IsDisabled") then
                        attempts[bestChest] = (attempts[bestChest] or 0) + 1
                        if attempts[bestChest] >= 3 then
                            -- ban lũy tiến: 60s, 120s, 240s... tối đa 300s
                            local f = (failCount[bestChest] or 0) + 1
                            failCount[bestChest] = f
                            blacklist[bestChest] = tick() + math.min(60 * 2 ^ (f - 1), 300)
                            attempts[bestChest] = 0
                            currentTarget = nil
                        end
                    else
                        attempts[bestChest] = nil
                        failCount[bestChest] = nil
                        collectedCnt += 1
                        currentTarget = nil
                    end
                end)
        end
    end
end)

-- LOGIC AUTO PICKUP FRUIT (NHẶT TRÁI ÁC QUỶ RƠI TRÊN MAP)
-- Trái spawn ngoài map là Tool nằm trực tiếp trong workspace (tên chứa "Fruit", có Handle).
-- Server chỉ cho nhặt khi nhân vật chạm vào Handle -> bay tới rồi đứng lên trái.
-- Khi đang nhặt, _G.FruitPickupBusy = true để Auto Farm / Material / Chest tạm dừng, nhặt xong tự chạy lại.
_G.MHSpawn(function()
    local attempts  = setmetatable({}, {__mode = "k"})  -- số lần thử mỗi trái
    local blacklist = setmetatable({}, {__mode = "k"})  -- trái không nhặt được: bỏ qua tạm thời

    local function fruitLog(...)
        if _G.FruitPickupDebug then
            print("[FruitPickup]", ...)
        end
    end

    local function getRoot()
        local c = LocalPlayer.Character
        return c and c:FindFirstChild("HumanoidRootPart")
    end

    -- Đã cầm trái cùng tên (game không cho cầm trùng 1 loại) -> khỏi bay tới nhặt vô ích
    local function alreadyHolding(name)
        local bp = LocalPlayer:FindFirstChild("Backpack")
        local ch = LocalPlayer.Character
        return (bp ~= nil and bp:FindFirstChild(name) ~= nil)
            or (ch ~= nil and ch:FindFirstChild(name) ~= nil)
    end

    -- Phân loại trái TỰ NHIÊN vs trái người chơi thả: lúc trái xuất hiện mà có người chơi (kể cả mình) đứng trong 45 studs
    -- thì coi là trái bị thả (không phải spawn tự nhiên).
    Q.fruitNatural = Q.fruitNatural or setmetatable({}, {__mode = "k"})
    local function classifyFruit(obj)
        if Q.fruitNatural[obj] ~= nil then return end
        local handle = obj:FindFirstChild("Handle") or obj:WaitForChild("Handle", 2)
        local pos = handle and handle:IsA("BasePart") and handle.Position
        if not pos then return end
        local natural = true
        for _, pl in ipairs(Players:GetPlayers()) do
            local r = pl.Character and pl.Character:FindFirstChild("HumanoidRootPart")
            if r and (r.Position - pos).Magnitude <= 45 then natural = false break end
        end
        Q.fruitNatural[obj] = natural
    end
    for _, o in ipairs(workspace:GetChildren()) do
        if (o:IsA("Tool") or o:IsA("Model")) and string.find(string.lower(o.Name), "fruit", 1, true) then
            task.spawn(function() pcall(classifyFruit, o) end)
        end
    end
    workspace.ChildAdded:Connect(function(o)
        if (o:IsA("Tool") or o:IsA("Model")) and string.find(string.lower(o.Name), "fruit", 1, true)
            and not Players:GetPlayerFromCharacter(o) then
            task.spawn(function() pcall(classifyFruit, o) end)
        end
    end)

    -- Trái gần nhất còn nhặt được
    local function findNearestFruit(hrp)
        local bestObj, bestHandle, bestDist
        local maxDist = tonumber(_G.FruitPickupMaxDistance) or math.huge

        for _, obj in ipairs(workspace:GetChildren()) do
            if (obj:IsA("Tool") or obj:IsA("Model"))
                and string.find(string.lower(obj.Name), "fruit", 1, true)
                and not Players:GetPlayerFromCharacter(obj) then

                local ban = blacklist[obj]
                local skipNatural = _G.NaturalFruitOnly and Q.fruitNatural[obj] == false
                if not (ban and tick() < ban) and not skipNatural and not alreadyHolding(obj.Name) then
                    local handle = obj:FindFirstChild("Handle")
                    -- không nhặt lại trái do chính mình thả ở vị trí Drop
                    if handle and _G.DropFruitPos and (handle.Position - _G.DropFruitPos).Magnitude <= 60 then handle = nil end
                    if handle and handle:IsA("BasePart") then
                        local d = (handle.Position - hrp.Position).Magnitude
                        if d <= maxDist and (not bestDist or d < bestDist) then
                            bestObj, bestHandle, bestDist = obj, handle, d
                        end
                    end
                end
            end
        end
        return bestObj, bestHandle
    end

    local FLY_SPEED = function() return tonumber(_G.FruitFlySpeed) or 300 end

    local function pickupFruit(fruit, handle)
        local function stillWanted()
            if not (_G.AutoPickupFruit and fruit.Parent == workspace and handle.Parent ~= nil) then return false end
            local hum = LocalPlayer.Character and LocalPlayer.Character:FindFirstChildOfClass("Humanoid")
            return hum ~= nil and hum.Health > 0
        end

        -- Sea 2: quả rơi ở trong/ngoài Thuyền Ma sẽ đi qua cùng bộ điều phối;
        -- trả về trạng thái TRANSIT để vòng nhặt không tính nhầm là lần nhặt thất bại.
        do
            local rootForTransit = getRoot()
            if World2 and rootForTransit and Q.enterIfNeeded(rootForTransit, handle.Position, "fruit") then
                fruitLog("Đang chuyển qua cổng Thuyền Ma; sẽ thử nhặt lại sau khi tới nơi")
                return false, "TRANSIT"
            end
        end

        -- 0) SEA 1: đang ở đảo dưới nước (Underwater City) mà trái nằm ở ngoài -> bay tới điểm thoát để ra ngoài trước.
        --    (bay thẳng ~57000 studs qua hư không sẽ không tới được / chết)
        do
            local r0 = getRoot()
            if World1 and r0 and r0.Position.X > 50000 and handle.Position.X < 50000 then
                local ex = Q.UNDERWATER_FRUIT_EXIT
                fruitLog("Đang ở đảo dưới nước (Sea 1) -> bay tới điểm thoát", ex)
                _G.FlyStraight(function() return ex end, FLY_SPEED(), stillWanted, 3)

                local t0, lastTouch = tick(), 0
                while stillWanted() and tick() - t0 < Q.PORTAL_WAIT + 12 do
                    local root = getRoot()
                    if not root or root.Position.X < 50000 then break end   -- đã ra ngoài
                    root.CFrame = CFrame.new(ex)
                    root.AssemblyLinearVelocity  = Vector3.zero
                    root.AssemblyAngularVelocity = Vector3.zero
                    if tick() - lastTouch > 1 and tick() - t0 >= Q.PORTAL_WAIT then
                        lastTouch = tick()
                        Q.touchUnderwaterExit(root, ex)
                    end
                    RunService.Heartbeat:Wait()
                end
                local r1 = getRoot()
                if not r1 or r1.Position.X > 50000 then
                    fruitLog("Chưa ra khỏi đảo dưới nước được")
                    return false
                end
                fruitLog("Đã ra khỏi đảo dưới nước -> bay đi nhặt trái")
            end
        end

        -- 0b) SEA 1: trái nằm ở ĐẢO DƯỚI NƯỚC (Underwater City) mà mình đang ở ngoài -> bay tới cổng vào (xoáy nước),
        --     gọi requestEntrance để xuống thành phố rồi mới bay đi nhặt trái.
        do
            local r0 = getRoot()
            if World1 and r0 and r0.Position.X < 50000 and handle.Position.X > 50000 then
                local gate = Q.getGate()
                fruitLog("Trái ở đảo dưới nước (Sea 1) -> bay tới cổng vào", gate)
                _G.FlyStraight(function() return gate end, FLY_SPEED(), stillWanted, 6)

                local entrance = Vector3.new(61163.8515625, 5.342342376708252, 1819.7841796875)
                local t0, lastReq = tick(), 0
                while stillWanted() and tick() - t0 < Q.PORTAL_WAIT + 20 do
                    local root = getRoot()
                    if not root or root.Position.X > 50000 then break end   -- đã xuống được dưới nước
                    gate = Q.getGate()
                    root.CFrame = CFrame.new(gate + Vector3.new(0, 2, 0))
                    root.AssemblyLinearVelocity  = Vector3.zero
                    root.AssemblyAngularVelocity = Vector3.zero
                    if tick() - lastReq > 3 and tick() - t0 >= Q.PORTAL_WAIT then
                        lastReq = tick()
                        local _, part = Q.getGate()
                        if part and typeof(firetouchinterest) == "function" then
                            pcall(function() firetouchinterest(root, part, 0); firetouchinterest(root, part, 1) end)
                        end
                        local commF = getCommF()
                        if commF then
                            pcall(function() commF:InvokeServer("requestEntrance", entrance) end)
                        end
                    end
                    RunService.Heartbeat:Wait()
                end
                local r1 = getRoot()
                if not r1 or r1.Position.X < 50000 then
                    fruitLog("Chưa xuống được đảo dưới nước")
                    return false
                end
                fruitLog("Đã xuống đảo dưới nước -> bay đi nhặt trái")
            end
        end

        -- 1) Bay THẲNG tới trái (bám theo vị trí hiện tại của Handle, không đi vòng, không tween)
        fruitLog("Bay thẳng tới", fruit.Name)
        local arrived = _G.FlyStraight(function()
            return handle.Parent and handle.Position or nil
        end, FLY_SPEED(), stillWanted, 2)
        if fruit.Parent ~= workspace then return true end -- đã bị nhặt/biến mất trong lúc bay
        if not arrived then return false end

        -- 2) Đứng đè lên Handle (mỗi frame) tới khi trái vào Backpack
        local t0 = tick()
        while stillWanted() and tick() - t0 < 3 do
            local root = getRoot()
            if not root then break end
            root.CFrame = CFrame.new(handle.Position)
            root.AssemblyLinearVelocity  = Vector3.zero
            root.AssemblyAngularVelocity = Vector3.zero

            if typeof(firetouchinterest) == "function" then
                pcall(function()
                    firetouchinterest(root, handle, 0)
                    firetouchinterest(root, handle, 1)
                end)
            end
            RunService.Heartbeat:Wait()
        end
        return fruit.Parent ~= workspace
    end

    while task.wait(0.5) do
        if _G.AutoPickupFruit then
            -- Tác vụ ưu tiên cao hơn; trái có thể giành quyền từ farm thường.
            -- Nếu cờ FruitPickupBusy do luồng mua Random Fruit đặt, không chạy lượt nhặt thứ hai.
            local higherPriorityBusy = not Q.SmartController.canRun("fruit")
            if not higherPriorityBusy and _G.FruitPickupBusy ~= true then
                local char = LocalPlayer.Character
                local hrp  = char and char:FindFirstChild("HumanoidRootPart")
                local hum  = char and char:FindFirstChildOfClass("Humanoid")

                if hrp and hum and hum.Health > 0 then
                    local fruit, handle = findNearestFruit(hrp)
                    if fruit then
                        _G.FruitPickupBusy = true
                        fruitLog("Thấy trái:", fruit.Name)

                        local okCall, picked, pickupState = pcall(pickupFruit, fruit, handle)
                        _G.FruitPickupBusy = false -- luôn nhả cờ, kể cả khi lỗi

                        -- Noclip tắt: trả lại va chạm cho nhân vật
                        pcall(function()
                            local c = LocalPlayer.Character
                            if c then
                                for _, part in ipairs(c:GetChildren()) do
                                    if part:IsA("BasePart") then part.CanCollide = true end
                                end
                            end
                        end)

                        if okCall and picked then
                            attempts[fruit] = nil
                            fruitLog("✅ Đã nhặt:", fruit.Name)
                        elseif _G.AutoPickupFruit then
                            if pickupState == "TRANSIT" then
                                -- Đang qua cổng: không tăng bộ đếm lỗi/blacklist trái.
                                task.wait(0.1)
                            else
                                -- Chưa nhặt được sau 3 lần -> bỏ qua trái này 60 giây
                                attempts[fruit] = (attempts[fruit] or 0) + 1
                                if attempts[fruit] >= 3 then
                                    blacklist[fruit] = tick() + 60
                                    attempts[fruit] = nil
                                    fruitLog("⚠️ Bỏ qua tạm thời:", fruit.Name)
                                end
                            end
                        end
                    end
                end
            end
        end
    end
end)


-- LOGIC AUTO RANDOM BONES & STORE FRUIT
-- Có cooldown giữa các lần đổi Bones để tránh spam remote; server vẫn tự xác thực số Bones cần thiết.
_G.MHSpawn(function()
    local nextBonesBuyAt = 0
    while task.wait(1) do
        if autoRandomBonesEnabled and tick() >= nextBonesBuyAt then
            nextBonesBuyAt = tick() + 8
            local okBuy = pcall(function()
                local remotes = ReplicatedStorage:FindFirstChild("Remotes")
                local commF = remotes and remotes:FindFirstChild("CommF_")
                if commF then commF:InvokeServer("Bones", "Buy", 1, 1) end
            end)
            if not okBuy then nextBonesBuyAt = tick() + 15 end
        end
    end
end)


-- =========================================================
-- AUTO REJOIN: tự vào lại server khi bị disconnect / kick / hiện bảng lỗi
-- =========================================================
_G.AutoRejoin = true
Q.Rejoin = { busy = false, lastAt = 0 }
function Q.Rejoin.go(reason, forceFresh)
    if not _G.AutoRejoin or Q.Rejoin.busy then return end
    Q.Rejoin.busy = true
    Q.Rejoin.tries = (Q.Rejoin.tries or 0) + 1
    print("[AutoRejoin] Lý do:", tostring(reason), "-> rejoin sau 2s (lần " .. Q.Rejoin.tries .. ")")
    task.wait(2)
    local TS = game:GetService("TeleportService")
    -- Giữ script chạy lại sau khi vào server mới (nếu executor hỗ trợ queue_on_teleport + đã biết nguồn script)
    pcall(function()
        local q = queue_on_teleport or (syn and syn.queue_on_teleport) or (fluxus and fluxus.queue_on_teleport)
        local src = _G.MinhHubSource or (getgenv and getgenv().MinhHubSource)
        if q and type(src) == "string" and src ~= "" then q(src) end
    end)
    -- Lần 1: về đúng server cũ (nếu còn người); thất bại / server đầy / đã đóng -> server mới (Teleport thường).
    local useSameServer = (not forceFresh) and Q.Rejoin.tries <= 1 and #Players:GetPlayers() > 1
    local ok, err = pcall(function()
        if useSameServer then
            TS:TeleportToPlaceInstance(game.PlaceId, game.JobId, LocalPlayer)
        else
            TS:Teleport(game.PlaceId, LocalPlayer)
        end
    end)
    if not ok then
        print("[AutoRejoin] Teleport lỗi:", tostring(err), "-> thử Teleport thường")
        pcall(function() TS:Teleport(game.PlaceId, LocalPlayer) end)
    end
    task.wait(12)           -- nếu vẫn còn ở đây sau 12s thì cho phép thử lại
    Q.Rejoin.busy = false
end

_G.MHSpawn(function()
    local GS = game:GetService("GuiService")
    pcall(function()
        GS.ErrorMessageChanged:Connect(function(msg)
            if msg and msg ~= "" then _G.MHSpawn(Q.Rejoin.go, "ErrorMessage: " .. tostring(msg)) end
        end)
    end)
    pcall(function()
        game:GetService("TeleportService").TeleportInitFailed:Connect(function(_, result, msg)
            -- Teleport vào server cũ thất bại (đầy / đóng / lỗi) -> chuyển sang server mới thay vì kẹt.
            Q.Rejoin.busy = false
            _G.MHSpawn(Q.Rejoin.go, "TeleportInitFailed: " .. tostring(result) .. " " .. tostring(msg), true)
        end)
    end)
    -- Bảng lỗi "Disconnected" của Roblox (CoreGui.RobloxPromptGui.promptOverlay.ErrorPrompt)
    local okCore, core = pcall(function() return game:GetService("CoreGui") end)
    if okCore and core then
        local prompt = core:WaitForChild("RobloxPromptGui", 30)
        local overlay = prompt and prompt:WaitForChild("promptOverlay", 30)
        if overlay then
            overlay.ChildAdded:Connect(function(c)
                if c.Name == "ErrorPrompt" then _G.MHSpawn(Q.Rejoin.go, "ErrorPrompt") end
            end)
            if overlay:FindFirstChild("ErrorPrompt") then _G.MHSpawn(Q.Rejoin.go, "ErrorPrompt (đã hiện)") end
            -- Watchdog: bảng lỗi vẫn còn sau lần thử đầu (không có sự kiện mới) -> thử lại mỗi 8s.
            while true do
                task.wait(8)
                if _G.AutoRejoin and overlay.Parent and overlay:FindFirstChild("ErrorPrompt") and not Q.Rejoin.busy then
                    _G.MHSpawn(Q.Rejoin.go, "ErrorPrompt (còn hiện)", Q.Rejoin.tries >= 1)
                end
            end
        end
    end
end)

-- =========================================================
-- AUTO UP RACE V2 (thử nghiệm): Alchemist -> 3 bông hoa -> Wenlocktoad
-- Remote theo mô tả phổ biến của game; chưa kiểm chứng được ngoài game, mọi bước đều in log [RaceV2].
-- =========================================================
Q.RV2 = { status = "Disabled", flowerTry = {} }
function Q.RV2.log(...)
    local t = table.concat({...}, " ")
    if Q.RV2.status ~= t then Q.RV2.status = t; print("[RaceV2]", t) end
end
function Q.RV2.hasV2()
    local ok, v = pcall(function()
        local d = LocalPlayer:FindFirstChild("Data")
        local r = d and d:FindFirstChild("Race")
        return r and r:FindFirstChild("Evolved") ~= nil
    end)
    return ok and v == true
end
function Q.RV2.flowerTool(i)
    local want = ({"blue flower", "red flower", "yellow flower"})[i]
    for _, c in ipairs({LocalPlayer:FindFirstChild("Backpack"), LocalPlayer.Character}) do
        if c then
            for _, t in ipairs(c:GetChildren()) do
                if t:IsA("Tool") and string.lower(t.Name) == want then return true end
            end
        end
    end
    return false
end
function Q.RV2.goTo(pos)
    local hrp = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
    if not hrp then return false end
    if (hrp.Position - pos).Magnitude > 15 then
        flyTo(CFrame.new(pos + Vector3.new(0, 4, 0)), nil, function() return _G.AutoRaceV2 end)
    end
    return _G.AutoRaceV2
end
function Q.RV2.npcPos(keyword)
    for _, c in ipairs(Q.questNpcCandidates(true)) do
        if string.find(string.lower(c.name), keyword, 1, true) then return c.pos end
    end
    return nil
end
_G.MHSpawn(function()
    while task.wait(1.5) do
        if not _G.AutoRaceV2 then _G.RaceV2Busy = false end
        if _G.AutoRaceV2 then
            local okRV, errRV = pcall(function()
                if not World2 then Q.RV2.log("Cần ở Sea 2") return end
                if getLevel() < 850 then Q.RV2.log("Cần Lv 850+") return end
                if Q.RV2.hasV2() then Q.RV2.log("Đã có Race V2 - xong") _G.AutoRaceV2 = false _G.RaceV2Busy = false return end
                if not Q.SmartController.canRun("racev2") then Q.RV2.log("Tạm dừng (chức năng khác đang chạy)") return end
                local commF = getCommF()
                if not commF then return end
                _G.RaceV2Busy = true   -- chiếm quyền điều khiển khi đang đi nhận quest / nhặt hoa / nộp

                local have = {Q.RV2.flowerTool(1), Q.RV2.flowerTool(2), Q.RV2.flowerTool(3)}
                local alchemist = Q.RV2.npcPos("alchemist")

                if not (have[1] and have[2] and have[3]) then
                    -- nhận quest (gọi lặp lại an toàn)
                    if alchemist and not Q.RV2.started then
                        Q.RV2.log("Bay tới Alchemist nhận quest")
                        if not Q.RV2.goTo(alchemist) then return end
                        local r1 = commF:InvokeServer("Alchemist", "1")
                        local r2 = commF:InvokeServer("Alchemist", "2")
                        print("[RaceV2] Alchemist 1/2 ->", tostring(r1), tostring(r2))
                        Q.RV2.started = true
                    end
                    -- thu thập hoa còn thiếu: Flower1/2/3 xuất hiện trong workspace (chạm vào để nhặt)
                    for i = 1, 3 do
                        if not have[i] then
                            local f = workspace:FindFirstChild("Flower" .. i)
                            local part = f and (f:IsA("BasePart") and f or f:FindFirstChildWhichIsA("BasePart", true))
                            if part then
                                Q.RV2.log("Nhặt Flower" .. i)
                                if Q.RV2.goTo(part.Position) then
                                    local hrp = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
                                    if hrp then
                                        pcall(function() hrp.CFrame = part.CFrame end)
                                        if typeof(firetouchinterest) == "function" then
                                            pcall(function() firetouchinterest(hrp, part, 0); firetouchinterest(hrp, part, 1) end)
                                        end
                                    end
                                end
                                return
                            end
                        end
                    end
                    _G.RaceV2Busy = false   -- đang chờ hoa -> nhả quyền để Auto Farm chạy bình thường
                    Q.RV2.log("Chờ hoa: " .. (have[1] and "" or "Blue(đêm) ") .. (have[2] and "" or "Red(Swan Pirate) ") .. (have[3] and "" or "Yellow(Zombie) ") .. "- hãy bật Auto Farm quái tương ứng")
                    return
                end

                -- đủ 3 hoa: nộp cho Alchemist rồi uống thuốc ở Wenlocktoad
                if alchemist then
                    Q.RV2.log("Đủ hoa -> nộp Alchemist")
                    if not Q.RV2.goTo(alchemist) then return end
                    print("[RaceV2] Alchemist 3 ->", tostring(commF:InvokeServer("Alchemist", "3")))
                end
                local wen = Q.RV2.npcPos("wenlocktoad")
                if wen then
                    Q.RV2.log("Tới Wenlocktoad")
                    if not Q.RV2.goTo(wen) then return end
                    print("[RaceV2] Wenlocktoad 1 ->", tostring(commF:InvokeServer("Wenlocktoad", "1")))
                    print("[RaceV2] Wenlocktoad 2 ->", tostring(commF:InvokeServer("Wenlocktoad", "2")))
                else
                    Q.RV2.log("Không thấy NPC Wenlocktoad")
                end
            end)
            if not okRV then _G.RaceV2Busy = false; print("[RaceV2] lỗi:", tostring(errRV)) end
        end
    end
end)

-- LOGIC AUTO STORE FRUIT v3: quét thông minh, chống spam, không cần equip trái
_G.StoreFruitStatus = "Disabled"
_G.MHSpawn(function()
    local failCount = setmetatable({}, {__mode = "k"})
    local retryAt = setmetatable({}, {__mode = "k"})
    local inFlight = setmetatable({}, {__mode = "k"})
    local lastAttemptAt = 0

    local function setStatus(t)
        if _G.StoreFruitStatus ~= t then
            _G.StoreFruitStatus = t
            print("[StoreFruit]", t)
        end
    end

    local function stillOwned(tool)
        if not tool or not tool.Parent then return false end
        local bp = LocalPlayer:FindFirstChild("Backpack")
        local char = LocalPlayer.Character
        return (bp and tool:IsDescendantOf(bp)) or (char and tool:IsDescendantOf(char)) or false
    end

    local function getFruitNames(tool)
        local names, seen = {}, {}
        local function add(value)
            if type(value) == "string" then
                value = value:gsub("^%s+", ""):gsub("%s+$", "")
                if value ~= "" and not seen[value] then
                    seen[value] = true
                    names[#names + 1] = value
                end
            end
        end
        -- Ưu tiên tên chuẩn do game gắn, sau đó mới thử tên Tool.
        pcall(function() add(tool:GetAttribute("OriginalName")) end)
        pcall(function() add(tool:GetAttribute("FruitName")) end)
        pcall(function()
            local fruitValue = tool:FindFirstChild("FruitName")
            if fruitValue and (fruitValue:IsA("StringValue") or fruitValue:IsA("TextValue")) then add(fruitValue.Value) end
        end)
        add(tool.Name)
        add((tool.Name:gsub(" Fruit$", "")))
        return names
    end

    -- Kho đầy -> bay tới vị trí đã lưu và thả trái xuống đó
    local function dropFruitAtPos(commF, tool)
        local pos = _G.DropFruitPos
        if not pos or not stillOwned(tool) then return false end
        local hum = LocalPlayer.Character and LocalPlayer.Character:FindFirstChildOfClass("Humanoid")
        if not hum then return false end
        _G.FruitPickupBusy = true
        local dropped = false
        local okAll, errAll = pcall(function()
            setStatus("📦 Kho đầy -> bay tới vị trí thả trái: " .. tool.Name)
            flyTo(CFrame.new(pos + Vector3.new(0, 3, 0)), 300, function() return autoStoreFruitEnabled and _G.DropFruitWhenFull end)
            task.wait(0.3)
            pcall(function() hum:EquipTool(tool) end)
            task.wait(0.4)
            local names = getFruitNames(tool)
            local attempts = {}
            for _, n in ipairs(names) do
                attempts[#attempts + 1] = {"DropFruit", n}
                attempts[#attempts + 1] = {"DropFruit", n, tool}
            end
            attempts[#attempts + 1] = {"DropFruit"}
            for _, args in ipairs(attempts) do
                if not stillOwned(tool) then dropped = true break end
                local ok, r = pcall(function() return commF:InvokeServer(table.unpack(args)) end)
                print("[DropFruit]", table.concat({tostring(args[1]), tostring(args[2])}, " "), "->", ok, tostring(r))
                local deadline = tick() + 0.7
                repeat task.wait(0.1) until not stillOwned(tool) or tick() >= deadline
                if not stillOwned(tool) then dropped = true break end
            end
        end)
        _G.FruitPickupBusy = false
        if not okAll then print("[DropFruit] lỗi:", tostring(errAll)) end
        setStatus(dropped and ("✅ Đã thả trái tại vị trí: " .. tool.Name) or ("⚠️ Chưa thả được " .. tool.Name .. " (xem console [DropFruit])"))
        return dropped
    end

    local function storeTool(commF, tool)
        if not tool or not tool:IsA("Tool") or not stillOwned(tool) then return end
        if not (_G.IsFruitTool and _G.IsFruitTool(tool)) then return end
        if inFlight[tool] then return end
        if retryAt[tool] and tick() < retryAt[tool] then return end
        -- Giới hạn tốc độ tổng thể để tránh spam RemoteFunction và làm giật game.
        if tick() - lastAttemptAt < 0.65 then return end

        inFlight[tool] = true
        lastAttemptAt = tick()
        local names = getFruitNames(tool)
        local lastResult = "server không trả kết quả"
        local confirmed = false

        -- Không equip/activate/click trái. Thử các kiểu tham số thường dùng,
        -- luôn giữ Tool trong Backpack nếu nó chưa được cầm.
        for _, fruitName in ipairs(names) do
            local attempts = {
                {"StoreFruit", fruitName, tool},
                {"StoreFruit", fruitName},
            }
            for _, args in ipairs(attempts) do
                if not stillOwned(tool) then confirmed = true; break end
                local ok, result = pcall(function()
                    return commF:InvokeServer(table.unpack(args))
                end)
                if ok then
                    lastResult = result == nil and "nil" or tostring(result)
                else
                    lastResult = "lỗi remote: " .. tostring(result)
                end
                -- Chờ server cập nhật Backpack trước khi quyết định thử tên/kiểu khác.
                local deadline = tick() + 0.75
                repeat
                    task.wait(0.1)
                    if not stillOwned(tool) then confirmed = true; break end
                until tick() >= deadline
                if confirmed then break end
            end
            if confirmed then break end
        end

        if confirmed or not stillOwned(tool) then
            setStatus("✅ Đã xác nhận cất trái: " .. tool.Name)
            failCount[tool] = nil
            retryAt[tool] = nil
        else
            failCount[tool] = (failCount[tool] or 0) + 1
            local tries = failCount[tool]
            local delay = math.min(60, 5 * (2 ^ math.min(tries - 1, 3)))
            retryAt[tool] = tick() + delay
            local lowRes = string.lower(lastResult)
            local looksFull = string.find(lowRes, "full", 1, true) or string.find(lowRes, "limit", 1, true)
                or string.find(lowRes, "max", 1, true) or string.find(lowRes, "space", 1, true) or string.find(lowRes, "enough", 1, true)
            if _G.DropFruitWhenFull and _G.DropFruitPos and (looksFull or tries >= 2) then
                inFlight[tool] = nil
                if dropFruitAtPos(commF, tool) then failCount[tool] = nil; retryAt[tool] = nil end
                return
            end
            setStatus("⚠️ Chưa xác nhận cất được " .. tool.Name .. " — phản hồi: " .. lastResult .. "; thử lại sau " .. delay .. " giây")
        end
        inFlight[tool] = nil
    end

    while task.wait(0.8) do
        if autoStoreFruitEnabled then
            local okLoop, err = pcall(function()
                local remotes = ReplicatedStorage:FindFirstChild("Remotes")
                local commF = remotes and remotes:FindFirstChild("CommF_")
                if not commF or not commF:IsA("RemoteFunction") then
                    setStatus("Không thấy RemoteFunction Remotes.CommF_")
                    return
                end
                -- Nhường quyền cho luồng nhặt/mua trái để tránh hai chức năng đụng nhau.
                if _G.FruitPickupBusy or _G.AutoRandomFruitBusy then return end

                local list = {}
                local backpack = LocalPlayer:FindFirstChild("Backpack")
                local char = LocalPlayer.Character
                if backpack then
                    for _, obj in ipairs(backpack:GetChildren()) do
                        if obj:IsA("Tool") and _G.IsFruitTool and _G.IsFruitTool(obj) then
                            list[#list + 1] = obj
                        end
                    end
                end
                if char then
                    for _, obj in ipairs(char:GetChildren()) do
                        if obj:IsA("Tool") and _G.IsFruitTool and _G.IsFruitTool(obj) then
                            list[#list + 1] = obj
                        end
                    end
                end

                if #list == 0 then
                    setStatus("Đang chờ trái ác quỷ trong Backpack...")
                    return
                end
                for _, tool in ipairs(list) do
                    if autoStoreFruitEnabled then storeTool(commF, tool) end
                    task.wait(0.15)
                end
            end)
            if not okLoop then
                setStatus("Lỗi Auto Store Fruit: " .. tostring(err))
                task.wait(1.5)
            end
        else
            if _G.StoreFruitStatus ~= "Disabled" then _G.StoreFruitStatus = "Disabled" end
        end
    end
end)

-- HÀM PHÂN LOẠI VŨ KHÍ: ƯU TIÊN TOOLTIP/ATTRIBUTE, KHÔNG TỰ CHỌN TOOL KHÁC LOẠI
local function isMatchingWeaponType(tool, targetType)
    if not tool or not tool:IsA("Tool") then return false end
    local target = string.lower(tostring(targetType or "Melee"))
    local name = string.lower(tool.Name)

    -- Tool.ToolTip là thuộc tính Roblox; một số bản script/game cũng dùng Attribute/StringValue.
    local tip = ""
    pcall(function() tip = string.lower(tostring(tool.ToolTip or "")) end)
    local attr = tool:GetAttribute("ToolTipType") or tool:GetAttribute("Type")
    if attr ~= nil then tip = string.lower(tostring(attr)) end
    local value = tool:FindFirstChild("ToolTipType")
    if value and value:IsA("StringValue") then tip = string.lower(value.Value) end

    if target == "melee" then
        if tip == "melee" then return true end
        local keys = {"combat", "black leg", "electro", "fishman karate", "dragon claw", "superhuman", "death step", "sharkman karate", "electric claw", "dragon talon", "godhuman", "sanguine art"}
        for _, key in ipairs(keys) do if string.find(name, key, 1, true) then return true end end
        return false
    elseif target == "sword" then
        if tip == "sword" then return true end
        -- Tên chỉ là fallback khi server không cung cấp ToolTip rõ ràng.
        local keys = {"katana", "saber", "cutlass", "sword", "yoru", "pole", "pipe", "trident", "scythe", "dagger", "bisento", "soul cane", "fox lamp", "cursed dual", "true triple", "hallow", "warden", "tushita", "yama", "shisui", "spikey trident", "dark blade"}
        for _, key in ipairs(keys) do if string.find(name, key, 1, true) then return true end end
        return false
    elseif target == "blox fruit" or target == "fruit" then
        if tip == "blox fruit" or tip == "fruit" then return true end
        -- FIX: Tool trái luôn có dấu gạch ngang (Dragon-Dragon, Leopard-Leopard...) hoặc có Fruit/OriginalName
        if tool:FindFirstChild("Fruit") ~= nil or tool:GetAttribute("Fruit") ~= nil or tool:GetAttribute("OriginalName") ~= nil then return true end
        if tip ~= "" and tip ~= "blox fruit" then return false end   -- đã có ToolTip khác (Melee/Sword/Gun) -> chắc chắn không phải trái
        if string.find(name, "%-") or string.find(name, "fruit", 1, true) then return true end
        local keys = {"rocket", "spin", "chop", "spring", "bomb", "smoke", "spike", "flame", "falcon", "ice", "sand", "dark", "diamond", "light", "rubber", "barrier", "ghost", "magma", "quake", "buddha", "love", "spider", "sound", "phoenix", "portal", "rumble", "pain", "blizzard", "gravity", "mammoth", "t-rex", "dough", "shadow", "venom", "control", "gas", "spirit", "dragon", "tiger", "kitsune", "yeti"}
        for _, key in ipairs(keys) do if string.find(name, key, 1, true) then return true end end
        return false
    elseif target == "gun" then
        if tip == "gun" then return true end
        -- Tool súng có remote bắn riêng
        if tool:FindFirstChild("RemoteFunctionShoot") or tool:FindFirstChild("RemoteEventShootGun") then return true end
        if tip ~= "" then return false end   -- đã có ToolTip khác -> không phải súng
        local keys = {"flintlock", "musket", "slingshot", "bazooka", "cannon", "rifle", "blaster", "kabucha", "dragonstorm", "guitar", "bow", "acidum", "hellfire", "revolver", "pistol"}
        for _, key in ipairs(keys) do if string.find(name, key, 1, true) then return true end end
        return false
    end
    return false
end
_G.MHIsWeaponType = isMatchingWeaponType

local function equipSelectedWeapon(weaponName)
    -- Menu là nguồn chính; đồng bộ _G để các module farm cùng dùng một lựa chọn.
    local targetW = tostring(weaponName or selectedWeapon or _G.SelectWeapon or "Melee")
    if targetW ~= "Melee" and targetW ~= "Sword" and targetW ~= "Blox Fruit" and targetW ~= "Gun" then targetW = "Melee" end
    selectedWeapon, _G.SelectWeapon = targetW, targetW

    local character = LocalPlayer.Character
    local backpack = LocalPlayer:FindFirstChild("Backpack")
    local humanoid = character and character:FindFirstChildOfClass("Humanoid")
    if not character or not backpack or not humanoid or humanoid.Health <= 0 then return false end

    -- Súng cụ thể do người dùng chọn trong danh sách (rỗng = tự chọn súng bất kỳ)
    local wantName = nil
    if targetW == "Gun" and type(_G.SelectGun) == "string" and _G.SelectGun ~= "" then wantName = _G.SelectGun end

    local currentTool = character:FindFirstChildOfClass("Tool")
    if currentTool and isMatchingWeaponType(currentTool, targetW) and (not wantName or currentTool.Name == wantName) then return true end

    -- Tìm chính xác trong balo. Không còn fallback trang bị Tool bất kỳ, nguyên nhân chính gây chọn sai.
    for pass = 1, 2 do
        for _, tool in ipairs(backpack:GetChildren()) do
            if tool:IsA("Tool") and isMatchingWeaponType(tool, targetW) and (not wantName or tool.Name == wantName) then
                pcall(function() humanoid:EquipTool(tool) end)
                task.wait(0.1)
                local equipped = character:FindFirstChildOfClass("Tool")
                if equipped == tool then return true end
                -- FIX: EquipTool không ăn (hay gặp với Trái Ác Quỷ) -> ép cầm trực tiếp
                pcall(function() tool.Parent = character end)
                task.wait(0.1)
                if character:FindFirstChildOfClass("Tool") == tool then return true end
            end
        end
        -- Không có súng đã chọn trong balo: nếu đang cầm 1 súng khác thì giữ, còn không thì lấy súng bất kỳ
        if not wantName then break end
        if currentTool and isMatchingWeaponType(currentTool, targetW) then return true end
        wantName = nil
    end
    warn("[Minh Hub] Không tìm thấy vũ khí đúng loại: " .. targetW .. ". Giữ nguyên trang bị hiện tại, không tự chọn nhầm.")
    return false
end
_G.EquipWeapon = equipSelectedWeapon

-- HỆ THỐNG FARM MATERIAL ĐA SEA (Sea 1 / 2 / 3)
-- Tìm quái theo TÊN trong workspace.Enemies, bay tới điểm hồi sinh (EnemySpawns) khi chưa có quái.
local MatFarm = {
    sea = World1 and 1 or (World2 and 2 or 3),
    cacheKey = nil,
    set = nil,
    points = nil,
    pointsAt = 0,
    locked = nil,
    warnKey = nil,
    lastEntrance = 0,
}

do
    local function notify(text)
        pcall(function()
            game:GetService("StarterGui"):SetCore("SendNotification", {
                Title = "Auto Farm Material",
                Text = text,
                Duration = 6,
            })
        end)
        print("[Material]", text)
    end

    -- Cố định khu farm Scrap Metal & Leather ở Sea 1: Pirate Village.
    -- Không lấy điểm spawn Pirate/Brute từ khu vực khác trên toàn map.
    local PIRATE_VILLAGE_MATERIAL_CENTER = Vector3.new(-1076.60, 27.30, 3960.73)
    local PIRATE_VILLAGE_MATERIAL_RADIUS = 900

    -- "Pirate [Lv. 35]" -> "Pirate"
    local function normalizeMobName(name)
        return (tostring(name):gsub("%s*%[.-%]%s*$", ""))
    end

    local function getPlayerRoot()
        local char = LocalPlayer.Character
        return char and char:FindFirstChild("HumanoidRootPart")
    end

    local function partPosition(obj)
        if obj:IsA("BasePart") then
            return obj.Position
        end
        local ok, cf = pcall(function() return obj:GetPivot() end)
        return ok and cf and cf.Position or nil
    end

    local function seaListText(perSea)
        local list = {}
        for sea = 1, 3 do
            if perSea[sea] then
                list[#list + 1] = "Sea " .. sea
            end
        end
        return table.concat(list, ", ")
    end

    -- Trả về (tập tên quái, dữ liệu) của material đang chọn ở Sea hiện tại; nil nếu không farm được.
    function MatFarm.getMobSet()
        local sel = selectedMaterialTarget
        local data = materialData[sel]

        if not data then
            if MatFarm.warnKey ~= "none" then
                MatFarm.warnKey = "none"
                notify("No material selected in the menu.")
            end
            return nil
        end

        local entry = data[MatFarm.sea]
        if not entry then
            local key = sel .. "_noSea" .. MatFarm.sea
            if MatFarm.warnKey ~= key then
                MatFarm.warnKey = key
                notify(sel .. " không rớt ở Sea " .. MatFarm.sea .. ". Hãy qua: " .. seaListText(data))
            end
            return nil
        end

        local key = sel .. "_" .. MatFarm.sea
        if MatFarm.cacheKey ~= key then
            MatFarm.cacheKey = key
            MatFarm.warnKey = nil
            MatFarm.set = {}
            for _, mobName in ipairs(entry.mobs) do
                MatFarm.set[mobName] = true
            end
            MatFarm.points = nil
            MatFarm.pointsAt = 0
            MatFarm.locked = nil
        end

        return MatFarm.set, entry
    end

    local function isMatMob(enemy)
        return enemy ~= nil and MatFarm.set ~= nil and MatFarm.set[normalizeMobName(enemy.Name)] == true
    end

    local function isAlive(enemy)
        if not enemy or not enemy.Parent then return false end
        local hum = enemy:FindFirstChildOfClass("Humanoid")
        return hum ~= nil and hum.Health > 0 and enemy:FindFirstChild("HumanoidRootPart") ~= nil
    end

    -- Với Scrap Metal & Leather ở Sea 1, chỉ nhận Pirate/Brute trong vùng Pirate Village.
    -- Phần kiểm tra khoảng cách ngang tránh đuổi theo mục tiêu ở đảo khác.
    local function isInsidePirateVillageMaterialArea(enemy)
        if MatFarm.sea ~= 1 or selectedMaterialTarget ~= "Scrap Metal & Leather" then
            return true
        end
        local root = enemy and enemy:FindFirstChild("HumanoidRootPart")
        if not root then return false end
        local delta = root.Position - PIRATE_VILLAGE_MATERIAL_CENTER
        local horizontalDistance = Vector3.new(delta.X, 0, delta.Z).Magnitude
        return horizontalDistance <= PIRATE_VILLAGE_MATERIAL_RADIUS
    end

    -- Quái rớt material gần người chơi nhất (giữ nguyên mục tiêu cũ khi còn sống để không đổi qua đổi lại).
    function MatFarm.getEnemy()
        local set = MatFarm.getMobSet()
        if not set then return nil end

        if MatFarm.locked and isAlive(MatFarm.locked) and isMatMob(MatFarm.locked)
            and isInsidePirateVillageMaterialArea(MatFarm.locked) then
            return MatFarm.locked
        end
        MatFarm.locked = nil

        local playerHrp = getPlayerRoot()
        if not playerHrp then return nil end

        local enemiesFolder = workspace:FindFirstChild("Enemies") or workspace
        local best, bestDist = nil, math.huge
        for _, enemy in ipairs(enemiesFolder:GetChildren()) do
            if isMatMob(enemy) and isAlive(enemy) and isInsidePirateVillageMaterialArea(enemy) then
                local d = (enemy.HumanoidRootPart.Position - playerHrp.Position).Magnitude
                if d < bestDist then
                    bestDist = d
                    best = enemy
                end
            end
        end

        MatFarm.locked = best
        return best
    end

    -- Danh sách điểm đứng chờ quái hồi sinh (lấy từ EnemySpawns của chính Sea đang chơi).
    function MatFarm.getPoints()
        local set, entry = MatFarm.getMobSet()
        if not set then return {} end

        if MatFarm.points and (tick() - MatFarm.pointsAt) < 15 then
            return MatFarm.points
        end

        -- Scrap Metal & Leather ở Sea 1 chỉ dùng một điểm chờ tại Pirate Village.
        -- Tránh vòng lặp đổi giữa nhiều EnemySpawns khiến nhân vật bay khỏi hòn đảo.
        if MatFarm.sea == 1 and selectedMaterialTarget == "Scrap Metal & Leather" then
            MatFarm.points = {PIRATE_VILLAGE_MATERIAL_CENTER}
            MatFarm.pointsAt = tick()
            return MatFarm.points
        end

        local found = {}
        local worldOrigin = workspace:FindFirstChild("_WorldOrigin")
        local spawns = worldOrigin and worldOrigin:FindFirstChild("EnemySpawns")

        if spawns then
            for pass = 1, 2 do
                for _, sp in ipairs(spawns:GetChildren()) do
                    local match = set[normalizeMobName(sp.Name)] == true
                    if not match and pass == 2 then
                        local low = string.lower(sp.Name)
                        for mobName in pairs(set) do
                            if string.find(low, string.lower(mobName), 1, true) then
                                match = true
                                break
                            end
                        end
                    end
                    if match then
                        local pos = partPosition(sp)
                        if pos then found[#found + 1] = pos end
                    end
                end
                if #found > 0 then break end
            end
        end

        local points = {}
        if #found > 0 then
            local hrp = getPlayerRoot()
            local origin = hrp and hrp.Position or found[1]
            table.sort(found, function(a, b)
                return (a - origin).Magnitude < (b - origin).Magnitude
            end)

            -- Chỉ lấy cụm điểm gần nhất, bỏ điểm trùng nhau để vòng quét ngắn gọn.
            local nearest = found[1]
            for _, pos in ipairs(found) do
                if #points >= 10 then break end
                if (pos - nearest).Magnitude <= 700 then
                    local dup = false
                    for _, p in ipairs(points) do
                        if (p - pos).Magnitude < 60 then dup = true break end
                    end
                    if not dup then points[#points + 1] = pos end
                end
            end
        else
            for _, pos in ipairs(entry.spots) do
                points[#points + 1] = pos
            end
        end

        MatFarm.points = points
        MatFarm.pointsAt = tick()
        return points
    end

    -- Sea 1: Underwater City (Fish Tail) cần "requestEntrance" mới vào được.
    -- Trả về true nếu vừa dịch chuyển (vòng lặp nên chờ frame sau).
    function MatFarm.enterIfNeeded(hrp, targetPos)
        if not hrp or not targetPos then return false end

        -- Sea 2 material farming shares the same Cursed Ship entrance coordinator.
        if World2 then
            return Q.enterIfNeeded(hrp, targetPos, "material")
        end

        if MatFarm.sea == 1 and targetPos.X > 50000 and hrp.Position.X < 50000 then
            if Q.flyToFishmanGate(hrp) then return true end   -- bay tới cổng vào trước
            if tick() - MatFarm.lastEntrance > 6 then
                MatFarm.lastEntrance = tick()
                pcall(function()
                    local remotes = ReplicatedStorage:FindFirstChild("Remotes")
                    local commF = remotes and remotes:FindFirstChild("CommF_")
                    if commF then
                        commF:InvokeServer("requestEntrance", Vector3.new(61163.8515625, 5.342342376708252, 1819.7841796875))
                    end
                end)
            end
            return true
        end

        -- Sea 1: đang ở Underwater City mà quái/điểm farm nằm ngoài -> bay ra qua xoáy nước trước.
        -- Lỗi cũ: không có chiều này nên vòng farm tween thẳng ~57000 studs qua hư không (bay "từ từ" cả phút mà không tới).
        -- Chưa ra được thì GIỮ NGUYÊN (return true), tuyệt đối không bay xuyên hư không.
        if MatFarm.sea == 1 and targetPos.X < 50000 and hrp.Position.X > 50000 then
            Q.leaveUnderwaterCity(hrp)
            return true
        end
        return false
    end
end

local function getTargetEnemy()
    local closestEnemy, shortestDistance = nil, math.huge
    local character = LocalPlayer.Character

    if character and character:FindFirstChild("HumanoidRootPart") then
        local playerPos = character.HumanoidRootPart.Position
        local enemiesFolder = workspace:FindFirstChild("Enemies") or workspace

        -- NEARBY MOBS: đánh quái gần nhất quanh nhân vật, không nhận quest, không bay đi xa
        if selectedFarmTarget == "Nearby Mobs" then
            local nearest, nearestDist = nil, tonumber(_G.NearbyMobRadius) or 400
            for _, v in pairs(enemiesFolder:GetChildren()) do
                local nhrp, nhum = v:FindFirstChild("HumanoidRootPart"), v:FindFirstChildOfClass("Humanoid")
                if nhrp and nhum and nhum.Health > 0 then
                    local nd = (nhrp.Position - playerPos).Magnitude
                    if nd < nearestDist then nearestDist = nd; nearest = v end
                end
            end
            return nearest
        end

        -- Cake Prince: ưu tiên boss đang sống; trước khi boss xuất hiện, chọn quái Cake Land gần nhất.
        -- Quái đúng quest được cộng ưu tiên nhẹ, nhưng không khiến nhân vật bay xuyên đảo chỉ để đuổi một mục tiêu xa.
        if selectedFarmTarget == "Cake Prince" then
            -- Ưu tiên boss đang sống trước mọi quái thường; hỗ trợ model nằm sâu trong Enemies.
            local boss = Q.FindLiveCakeBoss()
            if boss then return boss end
            -- Khi cổng đã mở/đủ điều kiện gọi boss thì không quay lại farm quái thường.
            if isCakePrinceReady then return nil end

            local _, _, preferredName = Q.GetCakeQuestData()
            local preferred = string.lower(tostring(preferredName or ""))
            local bestMob, bestScore = nil, math.huge
            local cakeCenter = CAKE_ISLAND_POS
            for _, mob in ipairs(enemiesFolder:GetChildren()) do
                local mobRoot = mob:FindFirstChild("HumanoidRootPart")
                local hum = mob:FindFirstChildOfClass("Humanoid")
                local name = string.lower(mob.Name)
                local isCakeLandMob = string.find(name, "cookie crafter", 1, true)
                    or string.find(name, "cake guard", 1, true)
                    or string.find(name, "baking staff", 1, true)
                    or string.find(name, "head baker", 1, true)
                if mobRoot and hum and hum.Health > 0 and isCakeLandMob
                    and (mobRoot.Position - cakeCenter).Magnitude <= 1800 then
                    local d = (mobRoot.Position - playerPos).Magnitude
                    local score = d - (preferred ~= "" and string.find(name, preferred, 1, true) and 125 or 0)
                    if score < bestScore then bestMob, bestScore = mob, score end
                end
            end
            return bestMob
        end

        -- Bones: xét cả 4 loại quái Haunted Castle, chỉ chọn trong khu vực để không đuổi nhầm quái ngoài đảo.
        -- Nếu quái quest đang ở gần thì ưu tiên; nếu không, chọn mục tiêu hợp lệ gần nhất để farm Bones liên tục.
        if selectedFarmTarget == "Bones" then
            if not World3 then return nil end
            local _, _, preferredName = GetHauntedQuestData()
            local preferred = string.lower(tostring(preferredName or ""))
            local boneCenter = HAUNTED_CASTLE_POS
            local bestMob, bestScore = nil, math.huge
            for _, mob in ipairs(enemiesFolder:GetChildren()) do
                local mobRoot = mob:FindFirstChild("HumanoidRootPart")
                local hum = mob:FindFirstChildOfClass("Humanoid")
                local name = string.lower(mob.Name)
                local isBoneMob = string.find(name, "reborn skeleton", 1, true)
                    or string.find(name, "living zombie", 1, true)
                    or string.find(name, "demonic soul", 1, true)
                    or string.find(name, "possessed mummy", 1, true)
                    or string.find(name, "posessed mummy", 1, true)
                if mobRoot and hum and hum.Health > 0 and isBoneMob
                    and (mobRoot.Position - boneCenter).Magnitude <= 1800 then
                    local d = (mobRoot.Position - playerPos).Magnitude
                    local score = d - (preferred ~= "" and string.find(name, preferred, 1, true) and 125 or 0)
                    if score < bestScore then bestMob, bestScore = mob, score end
                end
            end
            return bestMob
        end

        local questName, questLevel, questMobName = GetQuestData()
        local partialEnemy, partialDist = nil, math.huge

        -- LỰA CHỌN MỤC TIÊU CHO CAKE PRINCE (ưu tiên quái đúng quest đang nhận)
        local cakeTargetMob = nil
        if selectedFarmTarget == "Cake Prince" and not isCakePrinceReady and autoQuestEnabled and World3 then
            local _, _, cMob = Q.GetCakeQuestData()
            cakeTargetMob = string.lower(cMob)
        end

        -- LỰA CHỌN MỤC TIÊU CHO ĐẢO XƯƠNG
        local boneTargetMob = nil
        if selectedFarmTarget == "Bones" and autoQuestEnabled and World3 then
            local _, _, hMob = GetHauntedQuestData()
            boneTargetMob = string.lower(hMob)
        end

        for _, v in pairs(enemiesFolder:GetChildren()) do
            local hrp, humanoid = v:FindFirstChild("HumanoidRootPart"), v:FindFirstChild("Humanoid")
            if hrp and humanoid and humanoid.Health > 0 then
                local isMatchingTarget, mobName = false, string.lower(v.Name)
                if selectedFarmTarget == "Auto Level" then
                    local mScore = Q.mobMatches(v.Name, questMobName)
                    if mScore == 2 then
                        isMatchingTarget = true
                    elseif mScore == 1 then
                        local dPart = (hrp.Position - playerPos).Magnitude
                        if dPart < partialDist then partialDist = dPart; partialEnemy = v end
                    end
                elseif selectedFarmTarget == "Cake Prince" then
                    if not isCakePrinceReady then
                        if cakeTargetMob then
                            if string.find(mobName, cakeTargetMob, 1, true) then isMatchingTarget = true end
                        elseif string.find(mobName, "baking staff", 1, true) or string.find(mobName, "head baker", 1, true) or string.find(mobName, "cake guard", 1, true) or string.find(mobName, "cookie crafter", 1, true) or string.find(mobName, "cocoa warrior", 1, true) then 
                            isMatchingTarget = true 
                        end
                    end
                elseif selectedFarmTarget == "Bones" then
                    if boneTargetMob then
                        if string.find(mobName, boneTargetMob, 1, true) then 
                            isMatchingTarget = true 
                        end
                    else
                        if string.find(mobName, "reborn skeleton", 1, true) or string.find(mobName, "living zombie", 1, true) or string.find(mobName, "demonic soul", 1, true) or string.find(mobName, "possessed mummy", 1, true) or string.find(mobName, "posessed mummy", 1, true) then 
                            isMatchingTarget = true 
                        end
                    end
                elseif selectedFarmTarget == "Farm Boss" then
                    if selectedBossTarget ~= "None" and string.find(mobName, string.lower(selectedBossTarget), 1, true)
                        and not (selectedBossTarget == "Warden" and string.find(mobName, "chief", 1, true)) then isMatchingTarget = true end
                end

                if isMatchingTarget then
                    local distance = (hrp.Position - playerPos).Magnitude
                    -- Auto Level: ưu tiên quái gần khu quest/spawn (tránh "Pirate" ở đảo khác)
                    if selectedFarmTarget == "Auto Level" then
                        local mobPos
                        pcall(function()
                            local _, _, _, _, mp = GetQuestData()
                            mobPos = mp
                        end)
                        if mobPos then
                            local dSpawn = (hrp.Position - mobPos).Magnitude
                            local score = distance + math.max(0, dSpawn - 400) * 2
                            -- Quái cùng tên nhưng ở đảo khác (cách khu quest > 1500) thì bỏ qua, không bay theo.
                            if dSpawn > 1500 then score = math.huge end
                            if score < shortestDistance then
                                shortestDistance = score
                                closestEnemy = v
                            end
                        elseif distance < shortestDistance then
                            shortestDistance = distance
                            closestEnemy = v
                        end
                    elseif distance < shortestDistance then
                        shortestDistance = distance
                        closestEnemy = v
                    end
                end
            end
        end

        -- Không có quái trùng tên hoàn toàn -> dùng quái có tên gần giống nhất
        if not closestEnemy and partialEnemy then closestEnemy = partialEnemy end

        -- Dự phòng Cake Prince: quái quest chưa spawn -> đánh quái Đảo Bánh bất kỳ (vẫn tính vào bộ đếm Cake Prince)
        if selectedFarmTarget == "Cake Prince" and not isCakePrinceReady and not closestEnemy then
            for _, v in pairs(enemiesFolder:GetChildren()) do
                local hrp, humanoid = v:FindFirstChild("HumanoidRootPart"), v:FindFirstChild("Humanoid")
                if hrp and humanoid and humanoid.Health > 0 then
                    local mobName = string.lower(v.Name)
                    if string.find(mobName, "baking staff", 1, true) or string.find(mobName, "head baker", 1, true) or string.find(mobName, "cake guard", 1, true) or string.find(mobName, "cookie crafter", 1, true) or string.find(mobName, "cocoa warrior", 1, true) then
                        local distance = (hrp.Position - playerPos).Magnitude
                        if distance < shortestDistance then
                            shortestDistance = distance
                            closestEnemy = v
                        end
                    end
                end
            end
        end

        -- Dự phòng nếu quái Quest tại Đảo Xương chưa Spawn: Đánh quái xương bất kỳ
        if selectedFarmTarget == "Bones" and not closestEnemy then
            for _, v in pairs(enemiesFolder:GetChildren()) do
                local hrp, humanoid = v:FindFirstChild("HumanoidRootPart"), v:FindFirstChild("Humanoid")
                if hrp and humanoid and humanoid.Health > 0 then
                    local mobName = string.lower(v.Name)
                    if string.find(mobName, "reborn skeleton", 1, true) or string.find(mobName, "living zombie", 1, true) or string.find(mobName, "demonic soul", 1, true) or string.find(mobName, "possessed mummy", 1, true) or string.find(mobName, "posessed mummy", 1, true) then
                        local distance = (hrp.Position - playerPos).Magnitude
                        if distance < shortestDistance then
                            shortestDistance = distance
                            closestEnemy = v
                        end
                    end
                end
            end
        end
    end
    return closestEnemy
end

-- [TỐI ƯU] nhớ kết quả theo (sea, tên) để không phải lower()+find() mỗi frame cho từng quái
local __bossMemo = {}
local function isMobBoss(mobName)
    local key = tostring(currentSeaIndex) .. "|" .. mobName
    local m = __bossMemo[key]
    if m ~= nil then return m end
    local lowerName = string.lower(mobName)
    local res = false
    for _, bName in ipairs(seaBosses[currentSeaIndex] or {}) do
        if string.find(lowerName, string.lower(bName), 1, true) then res = true break end
    end
    __bossMemo[key] = res
    return res
end

-- [TỐI ƯU] Ảnh chụp danh sách quái còn sống, dùng CHUNG cho gom quái / Fast Attack / chống kéo quái lên cao.
-- Trước đây mỗi phần tự GetChildren() + FindFirstChild riêng nhiều lần mỗi giây; giờ quét 1 lần / 0.05s.
FA._snap, FA._snapAt = {}, 0
function FA.snapshot()
    local now = os.clock()
    if now - FA._snapAt < 0.05 then return FA._snap end
    FA._snapAt = now
    local out = {}
    local ef = workspace:FindFirstChild("Enemies")
    if ef then
        for _, m in ipairs(ef:GetChildren()) do
            if m:IsA("Model") then
                local hum = m:FindFirstChildOfClass("Humanoid")
                local h = m:FindFirstChild("HumanoidRootPart")
                if hum and h and hum.Health > 0 then out[#out + 1] = { model = m, hrp = h, hum = hum } end
            end
        end
    end
    FA._snap = out
    return out
end

-- =========================================================--
--     FAST ATTACK V3: ĐÁNH NHIỀU MOB CÙNG LÚC (mặc định 2)   --
-- =========================================================--
local RegisterAttack, RegisterHit, THit
FA.crra = 0

-- Remote của combat có thể chưa tồn tại ngay lúc script chạy.
-- Resolver này tự tìm lại định kỳ để Fast Attack không bị kẹt nil vĩnh viễn.
local function resolveCombatRemotes(force)
    if not force and tick() - FA.crra < 2 then return end
    FA.crra = tick()

    RegisterAttack, RegisterHit, THit = nil, nil, nil

    pcall(function()
        local modules = ReplicatedStorage:FindFirstChild("Modules")
        local net = modules and modules:FindFirstChild("Net")
        if not net then return end

        local function find(name)
            return net:FindFirstChild(name) or net:FindFirstChild(name, true)
        end

        RegisterAttack = find("RE/RegisterAttack")
        RegisterHit    = find("RE/RegisterHit")
        THit           = find("RE/THit")
    end)
end

resolveCombatRemotes(true)

-- [FIX FAST ATTACK] Game đổi định dạng RegisterHit nhiều lần (thêm id/hash) nên gọi cứng
-- RegisterHit:FireServer(hrp, pairs) bị server bỏ qua. Cách mới: HỌC định dạng thật từ lần đánh tay
-- của chính game (RegisterAttack/RegisterHit), rồi phát lại với danh sách mục tiêu mới.
FA.cap, FA.capA = nil, nil
FA._sending = false
pcall(function()
    if type(hookmetamethod) ~= "function" or type(getnamecallmethod) ~= "function" then return end
    local old
    old = hookmetamethod(game, "__namecall", (newcclosure or function(f) return f end)(function(self, ...)
        if not FA._sending and getnamecallmethod() == "FireServer" and typeof(self) == "Instance" then
            local nm = self.Name
            if nm == "RE/RegisterHit" then
                local a = table.pack(...)
                if typeof(a[1]) == "Instance" and type(a[2]) == "table" then FA.cap = a; FA.capAt = tick() end
            elseif nm == "RE/RegisterAttack" then
                FA.capA = table.pack(...)
            end
        end
        return old(self, ...)
    end))
end)

local function mhSend(remote, packed)
    FA._sending = true
    local ok = pcall(function() remote:FireServer(table.unpack(packed, 1, packed.n)) end)
    FA._sending = false
    return ok
end
local function mhId()
    return tostring(LocalPlayer.UserId):sub(2, 4) .. tostring(coroutine.running()):sub(11, 15)
end
-- Gửi 1 lượt đánh cho danh sách mục tiêu (validTargets: {model,hrp}); trả về true nếu đã gửi
function FA.sendHit(validTargets, pairList)
    if not RegisterHit then return false end
    local first = validTargets[1].hrp
    -- 1) RegisterAttack: dùng đúng tham số game từng gửi (mặc định 0)
    if RegisterAttack then
        mhSend(RegisterAttack, FA.capA or table.pack(0))
    end
    -- 2) RegisterHit
    local out
    if FA.cap then
        out = table.pack(table.unpack(FA.cap, 1, FA.cap.n))
        out[1] = first
        out[2] = pairList
    else
        -- chưa học được: thử định dạng mới (part, hits, {}, id); đánh tay 1 lần để script học đúng
        out = table.pack(first, pairList, {}, mhId())
        if not FA._warnedCap then
            FA._warnedCap = true
            warn("[Minh Hub] Fast Attack: chưa học được định dạng đánh. Hãy tự bấm đánh thường (M1) 1 lần vào quái, script sẽ tự học.")
        end
    end
    return mhSend(RegisterHit, out)
end

-- Có thể giảm/tăng tùy ping/server.
-- 0.025 = tối đa khoảng 40 chu kỳ/giây về phía client,
-- nhưng server vẫn có thể giới hạn tốc độ thực tế.
FA.interval = FA.interval or 0.05  -- ~20 lượt/giây (chỉnh trong Settings: Fast Attack Delay)
local attackRadius   = 90    -- giữ tầm đánh hợp lý, giảm lượng mục tiêu phải quét
local lastAttackTime = 0

-- FIX: số mob đánh cùng lúc lấy từ cài đặt "Fast Attack Targets" (mặc định 2) thay vì hằng số cố định.
local function getAttackLimit()
    return math.clamp(math.floor(tonumber(maxAttackTargets) or 2), 1, 6)
end

-- Người chơi gần đó (trừ bản thân, bỏ qua người đang có ForceField/safe zone) để Fast Attack đánh kèm quái.
function FA.getPlayerTargets(playerPos, limit)
    local list = {}
    if not FA.playerEnabled then return list end
    for _, plr in ipairs(Players:GetPlayers()) do
        if plr ~= LocalPlayer then
            local c = plr.Character
            local h = c and c:FindFirstChildOfClass("Humanoid")
            local r = c and c:FindFirstChild("HumanoidRootPart")
            if h and r and h.Health > 0 and not c:FindFirstChildOfClass("ForceField") then
                local d = (r.Position - playerPos).Magnitude
                if d <= attackRadius then
                    list[#list + 1] = { model = c, hrp = r, dist = d, isPlayer = true }
                end
            end
        end
    end
    table.sort(list, function(a, b) return a.dist < b.dist end)
    local out = {}
    for i = 1, math.min(#list, limit) do out[i] = list[i] end
    return out
end

-- Trả về danh sách {model = Model, hrp = HumanoidRootPart}.
-- Mục tiêu chính luôn đứng đầu, các mob còn lại ưu tiên mob gần MỤC TIÊU CHÍNH nhất.
-- Người chơi (nếu bật) được cộng thêm phía sau quái nên đánh cùng lúc cả quái lẫn người.
local function getAliveAttackTargets(maxTargets)
    local char = LocalPlayer.Character
    local playerHrp = char and char:FindFirstChild("HumanoidRootPart")
    if not playerHrp then return {} end

    local playerPos = playerHrp.Position
    local anchorPos = playerPos
    if typeof(targetEnemy) == "Instance" and targetEnemy.Parent then
        local tHrp = targetEnemy:FindFirstChild("HumanoidRootPart")
        if tHrp then anchorPos = tHrp.Position end
    end

    local result = {}
    local enemiesFolder = workspace:FindFirstChild("Enemies")
    local candidates = {}
    local seenModels = {}
    local maxAttackDistance = attackRadius

    -- Cake Prince có thể nằm sâu bên trong Folder/Model trong Enemies.
    -- Bản cũ chỉ quét GetChildren(), nên script có thể bay tới boss nhưng Fast Attack
    -- không đưa boss lồng bên trong vào danh sách mục tiêu để gửi hit.
    local function addAttackCandidate(mob)
        if typeof(mob) ~= "Instance" or not mob:IsA("Model") or seenModels[mob] then return end
        seenModels[mob] = true

        local hum = mob:FindFirstChildOfClass("Humanoid")
        local mobHrp = mob:FindFirstChild("HumanoidRootPart")
        if not hum or not mobHrp or hum.Health <= 0 then return end

        local distPlayer = (mobHrp.Position - playerPos).Magnitude
        if distPlayer <= maxAttackDistance then
            candidates[#candidates + 1] = {
                model = mob,
                hrp = mobHrp,
                dist = (mobHrp.Position - anchorPos).Magnitude,
                priority = (mob == targetEnemy) and 0 or 1,
            }
        end
    end

    if enemiesFolder then
        -- Quét các model trực tiếp để giữ vòng Fast Attack nhẹ; mục tiêu boss lồng sâu
        -- được thêm riêng ở dưới thông qua targetEnemy.
        for _, e in ipairs(FA.snapshot()) do addAttackCandidate(e.model) end
    end

    -- Luôn xét mục tiêu chính đang được farm, kể cả khi boss chưa nằm trực tiếp
    -- trong workspace.Enemies. Khoảng cách đánh vẫn được giới hạn như bình thường.
    if typeof(targetEnemy) == "Instance" and targetEnemy.Parent then
        addAttackCandidate(targetEnemy)
    end

    table.sort(candidates, function(a, b)
        if a.priority ~= b.priority then
            return a.priority < b.priority
        end
        return a.dist < b.dist
    end)

    local limit = math.min(getAttackLimit(), maxTargets or 20)
    for _, item in ipairs(candidates) do
        result[#result + 1] = item
        if #result >= limit then break end
    end

    -- Giới hạn tổng số mục tiêu (quái + người chơi). Bản cũ cộng thêm người chơi sau giới hạn
    -- quái, khiến một lượt có thể gửi hit cho nhiều mục tiêu hơn cấu hình.
    local remaining = math.max(0, limit - #result)
    if remaining > 0 then
        for _, p in ipairs(FA.getPlayerTargets(playerPos, math.min(FA.maxPlayers, remaining))) do
            result[#result + 1] = p
        end
    end
    return result
end

function FA.isFarming()
    return autoFarmEnabled
        or autoFarmMaterialEnabled
        or _G.AutoUnlockSeaBusy
        or _G.PirateRaidFarm
        or _G.EliteHunter
        or _G.TyrantFarm
        or _G.TyrantSummon
        or false
end

-- M1 TRÁI ÁC QUỶ ẢO: không click chuột / không click màn hình.
-- Mỗi tool trái có RemoteEvent "LeftClickRemote"; bắn thẳng về server với hướng tới quái
-- (giống hệt khi người chơi bấm M1) nên đánh được quái mà không cần tool:Activate hay VirtualUser.
function FA.getFruitRemote(tool)
    if not tool then return nil end
    local r = tool:FindFirstChild("LeftClickRemote")
    if r and r:IsA("RemoteEvent") then return r end
    return nil
end

function FA.fruitM1(tool, hrp, targetPos)
    local r = FA.getFruitRemote(tool)
    if not r then return false end
    local dir = Vector3.new(0, -1, 0)
    if hrp and targetPos then
        -- [FIX kéo quái lên cao] M1 trái ác quỷ đẩy/hút quái THEO HƯỚNG bắn. Trước đây hướng bắn chéo lên/xuống
        -- tuỳ độ cao nên nhiều trái (Magma, Light, Rubber...) hất quái bay lên. Giờ bắn gần như thẳng xuống đất
        -- (chỉ lệch ngang 15%) -> đòn đánh ép quái xuống thay vì nâng lên.
        local d = targetPos - hrp.Position
        local flat = Vector3.new(d.X, 0, d.Z)
        if flat.Magnitude > 0.01 then dir = (Vector3.new(0, -1, 0) + flat.Unit * 0.15).Unit end
    end
    FA._fruitAt = os.clock()
    local ok = pcall(function() r:FireServer(dir, 1) end)
    return ok
end

-- [FIX kéo quái lên cao] Chống quái bị hất bay: khi đang đánh bằng trái ác quỷ, quái gần mình mà bị nâng khỏi mặt đất
-- (vận tốc Y lớn hoặc cao hơn mặt đất > 8 studs) thì đặt lại xuống sát đất ngay. Tắt: FA.antiLift = false
FA.antiLift = true
do
    local rp = RaycastParams.new()
    rp.FilterType = Enum.RaycastFilterType.Exclude
    local last = 0
    local function clamp()
        if FA.antiLift == false then return end
        -- chạy khi đang farm hoặc vừa dùng M1 trái ác quỷ
        if not (FA.isFarming() or os.clock() - (FA._fruitAt or 0) < 3) then return end
        if os.clock() - last < 0.03 then return end
        last = os.clock()
        local ch = LocalPlayer.Character
        local myHrp = ch and ch:FindFirstChild("HumanoidRootPart")
        local ef = workspace:FindFirstChild("Enemies")
        if not myHrp or not ef then return end
        rp.FilterDescendantsInstances = { ef, ch }
        local mobs = {}
        for _, e in ipairs(FA.snapshot()) do
            local mob, mh = e.model, e.hrp
            if mh.Parent and not isMobBoss(mob.Name) then
                local d = (Vector3.new(mh.Position.X, 0, mh.Position.Z) - Vector3.new(myHrp.Position.X, 0, myHrp.Position.Z)).Magnitude
                if d <= 150 then mobs[#mobs + 1] = { mh = mh, d = d } end
            end
        end
        table.sort(mobs, function(x, y) return x.d < y.d end)
        for i = 1, math.min(#mobs, 10) do
            local mh = mobs[i].mh
            local res = workspace:Raycast(mh.Position + Vector3.new(0, 2, 0), Vector3.new(0, -500, 0), rp)
            if res then
                local lift = mh.Position.Y - res.Position.Y
                -- HRP quái đứng đất cao ~3 studs; cao hơn 5.5 là đang bị kéo/hất lên -> đặt lại xuống đất
                if lift > 5.5 then
                    mh.AssemblyLinearVelocity = Vector3.zero
                    mh.AssemblyAngularVelocity = Vector3.zero
                    mh.CFrame = CFrame.new(mh.Position.X, res.Position.Y + 3, mh.Position.Z) * (mh.CFrame - mh.CFrame.Position)
                elseif mh.AssemblyLinearVelocity.Y > 10 then
                    mh.AssemblyLinearVelocity = Vector3.new(mh.AssemblyLinearVelocity.X, 0, mh.AssemblyLinearVelocity.Z)
                end
            end
        end
    end
    RunService.Heartbeat:Connect(function() pcall(clamp) end)
    RunService.Stepped:Connect(function() pcall(clamp) end)
end

-- M1 SÚNG ẢO: không click chuột / không click màn hình.
-- Bắn thẳng remote của súng về phía quái (giống lúc người chơi bấm M1). Thử TẤT CẢ đường bắn có thể có:
--   1) Mọi RemoteEvent trong ReplicatedStorage.Modules.Net có tên chứa "shootgun"/"gun" (vd RE/ShootGunEvent)
--      -> FireServer(vị trí, {phần thân mục tiêu...}) và FireServer(vị trí, phần thân)
--   2) Remote nằm TRONG tool súng có tên chứa shoot/fire/gun (RemoteFunctionShoot, RemoteEventShootGun...)
--      -> InvokeServer / FireServer(vị trí, phần thân)
-- Lần đầu cầm mỗi súng sẽ in ra console các remote tìm thấy để dễ chẩn đoán ([MinhHub][Gun]).
FA.gunDiag = FA.gunDiag or {}
function FA.findGunNetRemotes()
    if FA.gunNet and (os.clock() - (FA.gunNetAt or 0)) < 5 then return FA.gunNet end
    FA.gunNetAt = os.clock()
    local list = {}
    pcall(function()
        local modules = ReplicatedStorage:FindFirstChild("Modules")
        local net = modules and modules:FindFirstChild("Net")
        if not net then return end
        for _, d in ipairs(net:GetDescendants()) do
            if d:IsA("RemoteEvent") then
                local n = string.lower(d.Name)
                if (string.find(n, "shootgun", 1, true) or string.find(n, "gunevent", 1, true)
                    or string.find(n, "gunshoot", 1, true)) and not string.find(n, "register", 1, true) then
                    list[#list + 1] = d
                end
            end
        end
    end)
    if #list == 0 then
        pcall(function()
            for _, d in ipairs(ReplicatedStorage:GetDescendants()) do
                if d:IsA("RemoteEvent") then
                    local n = string.lower(d.Name)
                    if (string.find(n, "shootgun", 1, true) or string.find(n, "gunshoot", 1, true)
                        or string.find(n, "gunevent", 1, true)) and not string.find(n, "register", 1, true) then
                        list[#list + 1] = d
                    end
                end
            end
        end)
    end
    FA.gunNet = list
    return list
end

-- Nhận diện súng: theo ToolTip/tên/remote, hoặc người dùng đang chọn loại vũ khí = Gun
function FA.isGunTool(tool)
    if not tool then return false end
    local isGun = isMatchingWeaponType(tool, "Gun")
    if not isGun and (selectedWeapon == "Gun" or _G.SelectWeapon == "Gun") then
        isGun = not isMatchingWeaponType(tool, "Blox Fruit") or tool:FindFirstChild("RemoteFunctionShoot") ~= nil
    end
    return isGun
end

-- AIM ẢO CHO SÚNG: script gốc của súng (tool.Activated) ngắm theo Mouse.Hit/Target = vị trí chuột trên màn hình.
-- Hook đọc Mouse.Hit / Mouse.Target / Mouse.UnitRay: trong lúc bắn thì trả về đúng vị trí QUÁI, nên
-- tool:Activate() (click ảo, KHÔNG click màn hình) bắn trúng quái dù chuột đang ở đâu.
function FA.installGunAim()
    if FA._gunAimHook ~= nil then return FA._gunAimHook end
    FA._gunAimHook = false
    if typeof(hookmetamethod) ~= "function" then return false end
    local okM, mouse = pcall(function() return LocalPlayer:GetMouse() end)
    if not okM or not mouse then return false end
    local wrap = (typeof(newcclosure) == "function") and newcclosure or function(f) return f end
    local isCaller = (typeof(checkcaller) == "function") and checkcaller or function() return false end
    local old
    local okH = pcall(function()
        old = hookmetamethod(game, "__index", wrap(function(self, key)
            if self == mouse and FA._aimPos and os.clock() < (FA._aimUntil or 0) and not isCaller() then
                if key == "Hit" then
                    return CFrame.new(FA._aimPos)
                elseif key == "Target" then
                    if FA._aimPart and FA._aimPart.Parent then return FA._aimPart end
                elseif key == "UnitRay" then
                    local cam = workspace.CurrentCamera
                    local org = cam and cam.CFrame.Position or FA._aimPos
                    local dir = FA._aimPos - org
                    if dir.Magnitude > 0.01 then return Ray.new(org, dir.Unit) end
                end
            end
            return old(self, key)
        end))
    end)
    -- Nhiều súng ngắm theo UserInputService:GetMouseLocation() -> trả về vị trí quái trên màn hình khi đang bắn
    pcall(function()
        local UIS_ = game:GetService("UserInputService")
        local oldNc
        oldNc = hookmetamethod(game, "__namecall", wrap(function(self, ...)
            if self == UIS_ and FA._aimPos and os.clock() < (FA._aimUntil or 0) and not isCaller()
                and getnamecallmethod() == "GetMouseLocation" then
                local cam = workspace.CurrentCamera
                if cam then
                    local v, on = cam:WorldToViewportPoint(FA._aimPos)
                    if on and v.Z > 0 then return Vector2.new(v.X, v.Y + 36) end
                end
            end
            return oldNc(self, ...)
        end))
    end)
    FA._gunAimHook = okH and old ~= nil
    return FA._gunAimHook
end

-- Bắn súng GIỐNG CLICK M1 THẬT: mỗi nhịp (~0,11s) làm đúng chuỗi người chơi làm khi bấm chuột trái với súng:
--   1) aim ảo: Mouse.Hit/Target trỏ vào quái (hook hookmetamethod) -> script gốc của súng ngắm đúng quái
--   2) click chuột trái ảo (VirtualInputManager) tại vị trí quái trên màn hình
--   3) tool:Activate()  (kích hoạt Tool.Activated như khi click)
-- Remote bắn trực tiếp (RE/ShootGunEvent, RemoteFunctionShoot...) mặc định TẮT vì dễ bị server bỏ qua / làm súng
-- vào trạng thái reload; muốn bật lại: FA.gunRemoteEnabled = true.
-- [FIX] Khi người chơi đang mở/đưa chuột vào menu thì KHÔNG click ảo lên màn hình (click ảo kéo con trỏ đi chỗ khác
-- làm không bấm được nút M / menu). Lúc đó súng chỉ dùng tool:Activate() + aim ảo.
function FA.userOverHub()
    local gui = _G.MinhHubMenuGui
    if not gui or not gui.Parent then return false end
    local main = gui:FindFirstChild("MainFrame")
    if main and main.Visible and gui.Enabled then return true end -- menu đang mở
    local btn = gui:FindFirstChild("MinhHubOpenButton")
    if btn and btn.Visible then
        local ok, m = pcall(function() return game:GetService("UserInputService"):GetMouseLocation() end)
        if ok and m then
            local p, sz, pad = btn.AbsolutePosition, btn.AbsoluteSize, 40
            for _, y in ipairs({ m.Y, m.Y - 36 }) do
                if m.X >= p.X - pad and m.X <= p.X + sz.X + pad and y >= p.Y - pad and y <= p.Y + sz.Y + pad then return true end
            end
        end
    end
    return false
end

FA.gunRemoteEnabled = false
FA.gunScreenClick = true   -- click ảo vào vị trí quái trên màn hình (cần để súng thật sự bắn trúng)
FA.gunClickInterval = 0.07
function FA.gunM1(tool, hrp, targets)
    if not FA.isGunTool(tool) then return false end

    local first = targets and targets[1]
    if not first or not first.hrp or not first.hrp.Parent then return false end
    if FA.gunClickEnabled == false then return false end
    if os.clock() - (FA._gunAt or 0) < (FA.gunClickInterval or 0.07) then return true end   -- nhịp click; vẫn tính là đã bắn
    FA._gunAt = os.clock()

    local pos = first.hrp.Position
    local fired = false

    -- 1) Aim ảo vào quái (giữ 0,45s để bao phủ cả thời gian xử lý Activated của súng)
    local hookOk = FA.installGunAim()
    if hookOk then
        FA._aimPos, FA._aimPart, FA._aimUntil = pos, first.hrp, os.clock() + 0.45
    end

    -- 2) Click chuột trái ảo (input thật -> súng tự nhận Activated). Nếu quái ngoài màn hình thì quay camera nhìn vào quái.
    -- [FIX] Mặc định KHÔNG click ảo lên màn hình (làm bấm trúng nút giao diện + giật camera).
    -- Có aim ảo (hook Mouse.Hit) thì chỉ dùng tool:Activate(); chỉ khi không hook được mới click ảo như cũ.
    -- Muốn bật lại click ảo: FA.gunScreenClick = true
    local clicked, activated = false, false
    if (FA.gunScreenClick or not hookOk) and okVIM and VirtualInputManager and not FA.userOverHub() then
        local cam = workspace.CurrentCamera
        if cam then
            local v, onScreen = cam:WorldToViewportPoint(pos)
            if not (onScreen and v.Z > 0) then
                pcall(function() cam.CFrame = CFrame.lookAt(cam.CFrame.Position, pos) end)
                v, onScreen = cam:WorldToViewportPoint(pos)
            end
            local vp = cam.ViewportSize
            local x, y = vp.X / 2, vp.Y / 2
            if onScreen and v.Z > 0 then
                x = math.clamp(v.X, 5, vp.X - 5)
                y = math.clamp(v.Y, 5, vp.Y - 5)
            end
            local inset = 0
            pcall(function() inset = game:GetService("GuiService"):GetGuiInset().Y end)
            local cx, cy = x, y + inset
            task.spawn(function()
                pcall(function()
                    VirtualInputManager:SendMouseButtonEvent(cx, cy, 0, true, game, 0)
                    task.wait(0.02)
                    VirtualInputManager:SendMouseButtonEvent(cx, cy, 0, false, game, 0)
                end)
            end)
            clicked = true
        end
    end

    -- 3) Không có click ảo thì dùng tool:Activate() thay thế (tránh bắn đôi)
    if not clicked then
        activated = pcall(function() tool:Activate() end)
    end
    fired = clicked or activated

    -- 4) (tuỳ chọn) remote bắn trực tiếp
    local netCount, toolCount = 0, 0
    if FA.gunRemoteEnabled then
        local parts = {}
        for i = 1, math.min(#targets, 6) do
            if targets[i].hrp and targets[i].hrp.Parent then parts[#parts + 1] = targets[i].hrp end
        end
        for _, ev in ipairs(FA.findGunNetRemotes()) do
            if ev.Parent then
                if pcall(function() ev:FireServer(pos, parts) end) then netCount = netCount + 1 end
            end
        end
        for _, d in ipairs(tool:GetDescendants()) do
            local n = string.lower(d.Name)
            if string.find(n, "shoot", 1, true) or string.find(n, "fire", 1, true) or string.find(n, "gun", 1, true) then
                if d:IsA("RemoteFunction") then
                    task.spawn(function() pcall(function() d:InvokeServer(pos, first.hrp) end) end)
                    toolCount = toolCount + 1
                elseif d:IsA("RemoteEvent") then
                    if pcall(function() d:FireServer(pos, parts) end) then toolCount = toolCount + 1 end
                end
            end
        end
        fired = fired or (netCount + toolCount > 0)
    end
    FA._gunRemoteAt = (netCount + toolCount > 0) and os.clock() or FA._gunRemoteAt

    FA.gunLast = string.format("%s | click=%s activate=%s hook=%s remote=%d", tool.Name,
        tostring(clicked), tostring(activated), tostring(FA._gunAimHook), netCount + toolCount)
    if not FA.gunDiag[tool.Name] then
        FA.gunDiag[tool.Name] = true
        print(string.format("[MinhHub][Gun] %s | click M1 ảo: %s | Activate: %s | aim ảo (hookmetamethod): %s",
            tool.Name, tostring(clicked), tostring(activated), tostring(FA._gunAimHook)))
    end
    return fired
end

-- AUTO CLICK SÚNG (KHÔNG kéo chuột, KHÔNG xoay camera):
-- Click chuột ảo ngay tại chỗ con trỏ đang đứng; hướng bắn do aim ảo (hook Mouse.Hit/Target) trỏ vào quái.
-- Nếu executor không có hookmetamethod thì chỉ dùng tool:Activate() (cũng không di chuyển chuột).
FA.gunClickEnabled = true
function FA.gunClick(tool, targets)
    -- gunM1 đã thực hiện đủ chuỗi click M1 (aim ảo + click ảo + Activate) theo nhịp riêng; chỉ gọi lại nó.
    if not FA.gunClickEnabled or not FA.isGunTool(tool) then return false end
    return FA.gunM1(tool, nil, targets)
end

-- =========================================================
-- [MỚI] FARM LEVEL ĐỔI BÃI NHANH: hết quái ở bãi 1 -> bay sang bãi 2 ngay, không đứng chờ hồi sinh
--  * Gom các điểm hồi sinh (EnemySpawns) cùng tên quái quanh khu quest thành các "bãi" (cách nhau > 120 studs)
--  * Bãi hiện tại không còn quái sống > 1.2s -> chuyển sang bãi kế tiếp (ưu tiên bãi đang có quái đã tải)
--  * Tắt tính năng: _G.CampRotate = false
-- =========================================================
Q.camp = { idx = 1, key = nil, emptySince = nil, camps = nil, campsAt = 0, campsKey = nil }
local function campNorm(n)
    local x = string.lower(tostring(n))
    x = string.gsub(x, "%s*%[.-%]%s*$", "")
    x = string.gsub(x, "possessed", "posessed")
    return x
end
function Q.getCamps(mobName, nearPos)
    local C = Q.camp
    local key = tostring(mobName) .. "|" .. (nearPos and (math.floor(nearPos.X / 100) .. "," .. math.floor(nearPos.Z / 100)) or "?")
    if C.camps and C.campsKey == key and tick() - C.campsAt < 15 then return C.camps end
    local want = campNorm(mobName)
    local wo = workspace:FindFirstChild("_WorldOrigin")
    local spawns = wo and wo:FindFirstChild("EnemySpawns")
    local camps = {}
    if spawns then
        for _, sp in ipairs(spawns:GetChildren()) do
            if campNorm(sp.Name) == want then
                local pos
                if sp:IsA("BasePart") then pos = sp.Position else
                    local ok, cf = pcall(function() return sp:GetPivot() end)
                    pos = ok and cf and cf.Position or nil
                end
                if pos and (not nearPos or (pos - nearPos).Magnitude <= 1500) then
                    local placed = false
                    for _, c in ipairs(camps) do
                        if (c.pos - pos).Magnitude <= 120 then
                            c.n = c.n + 1
                            c.pos = (c.pos * (c.n - 1) + pos) / c.n
                            placed = true
                            break
                        end
                    end
                    if not placed then camps[#camps + 1] = { pos = pos, n = 1 } end
                end
            end
        end
    end
    C.camps, C.campsKey, C.campsAt = camps, key, tick()
    return camps
end
local function campAlive(mobName, center, radius)
    local ef = workspace:FindFirstChild("Enemies")
    if not ef then return 0 end
    local want, n = campNorm(mobName), 0
    for _, m in ipairs(ef:GetChildren()) do
        local h = m:FindFirstChildOfClass("Humanoid")
        local r = m:FindFirstChild("HumanoidRootPart")
        if h and r and h.Health > 0 and campNorm(m.Name) == want and (r.Position - center).Magnitude <= radius then n = n + 1 end
    end
    return n
end
-- Trả về toạ độ bãi cần tới (nil nếu chỉ có 1 bãi -> dùng cách cũ)
function Q.pickCamp(mobName, nearPos)
    if _G.CampRotate == false or not mobName then return nil end
    local C = Q.camp
    local camps = Q.getCamps(mobName, nearPos)
    if #camps < 2 then return nil end
    local hrp = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
    if C.key ~= tostring(mobName) then
        C.key, C.emptySince = tostring(mobName), nil
        -- bắt đầu ở bãi gần người chơi nhất
        local bd = math.huge
        for i, c in ipairs(camps) do
            local d = hrp and (c.pos - hrp.Position).Magnitude or 0
            if d < bd then bd, C.idx = d, i end
        end
    end
    if C.idx > #camps then C.idx = 1 end
    local cur = camps[C.idx]
    if campAlive(mobName, cur.pos, 130) > 0 then
        C.emptySince = nil
        return cur.pos
    end
    -- bãi này chưa thấy quái: chỉ coi là "hết" khi đã tới nơi (tránh đổi bãi khi đang bay tới)
    local near = hrp and (hrp.Position - cur.pos).Magnitude <= 160
    if not near then C.emptySince = nil return cur.pos end
    C.emptySince = C.emptySince or tick()
    if tick() - C.emptySince >= 1.2 then
        C.emptySince = nil
        -- ưu tiên bãi khác đang có quái đã tải, không có thì bãi kế tiếp theo vòng
        local nextIdx
        for step = 1, #camps - 1 do
            local i = ((C.idx - 1 + step) % #camps) + 1
            if campAlive(mobName, camps[i].pos, 130) > 0 then nextIdx = i break end
        end
        C.idx = nextIdx or ((C.idx % #camps) + 1)
        cur = camps[C.idx]
        pcall(function() LocalPlayer:RequestStreamAroundAsync(cur.pos) end) -- tải sẵn quái ở bãi mới
    end
    return cur.pos
end

local function performFastAttackV3()
    if not fastAttackEnabled then return end
    resolveCombatRemotes(false)
    -- Auto: có mục tiêu trong tầm là tự đánh, không cần bật chế độ farm.
    if not (FA.auto or FA.isFarming()) then return end

    local now = tick()
    if now - lastAttackTime < FA.interval then return end
    lastAttackTime = now

    local char = LocalPlayer.Character
    if not char then return end

    local hum = char:FindFirstChildOfClass("Humanoid")
    local hrp = char:FindFirstChild("HumanoidRootPart")
    if not hum or hum.Health <= 0 or not hrp then return end

    local targets = getAliveAttackTargets(getAttackLimit())
    if #targets == 0 then return end

    local tool = char:FindFirstChildOfClass("Tool")
    -- Trái ác quỷ: M1 qua remote riêng; không click chuột.
    local fruitM1 = false
    if tool then
        local aim = targets[1] and targets[1].hrp and targets[1].hrp.Position
        fruitM1 = FA.fruitM1(tool, hrp, aim)
    end

    -- Súng v2: chỉ gọi 1 lần mỗi vòng, tự chọn mục tiêu trong tầm
    local isGunTool = FA.isGunTool(tool)
    local gunM1 = false
    if tool and not fruitM1 and isGunTool then
        gunM1 = FA.gunM1(tool, hrp, targets)
    end
    local hasCombatRemote = (RegisterHit ~= nil) or (THit ~= nil)
    -- Khi RegisterHit/THit có sẵn, dùng một luồng đánh qua remote. Tránh gọi Activate +
    -- VirtualUser đồng thời vì dễ tạo input/animation trùng và làm giật màn hình.
    if tool and not fruitM1 and not gunM1 and not isGunTool and not hasCombatRemote
        and os.clock() - (FA._toolActivateAt or 0) >= 0.16 then
        FA._toolActivateAt = os.clock()
        pcall(function() tool:Activate() end)
    end

    -- Chỉ dùng click ảo làm phương án dự phòng khi KHÔNG có tool và combat remote.
    if not tool and not fruitM1 and not gunM1 and not isGunTool and not hasCombatRemote
        and okVU and VirtualUser and os.clock() - (FA._vuAt or 0) > 0.18 then
        FA._vuAt = os.clock()
        pcall(function()
            VirtualUser:CaptureController()
            VirtualUser:ClickButton1(Vector2.new(800, 800))
        end)
    end

    -- Gửi một gói RegisterHit cho cả danh sách mục tiêu; không lặp RegisterHit/THit
    -- nhiều lần trong cùng một lượt tấn công.
    local validTargets, pairList = {}, {}
    for i = 1, #targets do
        local t = targets[i]
        if t and t.model and t.model.Parent and t.hrp and t.hrp.Parent then
            validTargets[#validTargets + 1] = t
            pairList[#pairList + 1] = { t.model, t.hrp }
        end
    end
    if #validTargets == 0 then return end

    if RegisterHit then
        FA.sendHit(validTargets, pairList)
        -- Không có tool nào được kích hoạt bằng tay: thêm 1 nhịp Activate để animation/đòn đánh thật xảy ra
        if tool and not isGunTool and not fruitM1 and os.clock() - (FA._toolActivateAt or 0) >= 0.3 then
            FA._toolActivateAt = os.clock()
            pcall(function() tool:Activate() end)
        end
    elseif THit then
        -- Remote tương thích cũ chỉ dùng khi không có RegisterHit.
        for i = 1, math.min(#validTargets, getAttackLimit()) do
            local t = validTargets[i]
            pcall(function() THit:FireServer(t.hrp) end)
        end
    elseif RegisterAttack then
        pcall(function() RegisterAttack:FireServer(0) end)
    end
end

-- Độ cao bay khi farm (theo thanh "Độ cao Farm")
function FA.hoverH()
    local h = (farmDistanceHeight and farmDistanceHeight > 0) and farmDistanceHeight or 35
    -- Trái Ác Quỷ dùng cùng độ cao với Melee / Sword (theo thanh "Độ cao Farm").
    -- Muốn hạ thấp riêng khi cầm fruits: đặt _G.FruitHoverHeight = số (mặc định: không dùng).
    local fh = tonumber(_G.FruitHoverHeight) or 25   -- [FIX] trái ác quỷ có tầm ngắn: tối đa 25 studs trên đầu quái (không bay quá cao)
    if fh then
        local ch = LocalPlayer.Character
        local tl = ch and ch:FindFirstChildOfClass("Tool")
        if tl and isMatchingWeaponType(tl, "Blox Fruit") then
            h = math.min(h, fh)
        end
    end
    return h
end

-- Lấy vị trí đứng theo Select Type Farm.
-- Behind dùng hướng nhìn của mục tiêu; với waypoint Vector3 chưa có hướng, fallback về Above.
function FA.getFarmPosition(target, height)
    local targetRoot = target
    if typeof(targetRoot) == "Instance" and targetRoot:IsA("Model") then
        targetRoot = targetRoot:FindFirstChild("HumanoidRootPart")
    end

    local position
    local lookVector
    if typeof(targetRoot) == "Instance" and targetRoot:IsA("BasePart") then
        position = targetRoot.Position
        lookVector = targetRoot.CFrame.LookVector
    elseif typeof(targetRoot) == "Vector3" then
        position = targetRoot
    else
        return nil
    end

    local h = tonumber(height)
    if h == nil then h = FA.hoverH() end

    local farmType = _G.MHFarmType or "Above"
    if farmType == "Behind" and lookVector then
        return position - lookVector * 6 + Vector3.new(0, 3, 0)
    elseif farmType == "Below" then
        return position - Vector3.new(0, h, 0)
    end
    return position + Vector3.new(0, h, 0)
end

-- Đứng trên đầu quái MƯỢT, không rung màn hình:
--  * giữ nguyên hướng nhân vật (chỉ xoay quanh trục Y), không copy hướng quay của quái
--  * vùng chết ~1.5 studs: lệch nhỏ thì không chỉnh (trước đây chỉnh 20 lần/giây làm camera rung)
--  * lệch vừa thì kéo dần (lerp), lệch lớn mới nhảy thẳng tới
function FA.hoverSet(hrp, pos)
    local cur = hrp.Position
    local d = (pos - cur).Magnitude
    hrp.AssemblyLinearVelocity = Vector3.zero
    hrp.AssemblyAngularVelocity = Vector3.zero
    if d < 1.5 then return end
    local _, yaw, _ = hrp.CFrame:ToOrientation()
    local nxt = (d > 25) and pos or cur:Lerp(pos, 0.45)
    hrp.CFrame = CFrame.new(nxt) * CFrame.fromOrientation(0, yaw, 0)
end

-- [MỚI] AUTO DODGE (né chiêu quái / boss): tự nâng độ cao đứng farm trong thời gian ngắn khi
--   (1) phát hiện quái/boss gần đó đang tung chiêu (animation hành động không lặp), hoặc
--   (2) vừa bị mất máu đột ngột, hoặc
--   (3) máu thấp (< 30%) -> bay cao hơn tới khi hồi lại > 55%.
-- Cách làm: bọc FA.hoverH() cộng thêm độ cao; mọi chế độ farm đang dùng FA.hoverH() (Auto Farm, Boss, Elite, Tyrant, Pirate Raid...)
-- đều tự hưởng. Chỉnh được bằng _G.DodgeExtraHeight (mặc định 45) và _G.DodgeSeconds (mặc định 1.2).
;(function()
    local DG = { until_ = 0, low = false, lastHp = nil, status = "off" }
    _G.MHDodge = DG
    local ACTION = {
        [Enum.AnimationPriority.Action] = true,
        [Enum.AnimationPriority.Action2] = true,
        [Enum.AnimationPriority.Action3] = true,
        [Enum.AnimationPriority.Action4] = true,
    }

    local origH = FA.hoverH
    FA.hoverH = function()
        local h = origH()
        if _G.AutoDodge then
            if DG.low then
                h = h + (tonumber(_G.DodgeExtraHeight) or 45) + 40
            elseif tick() < DG.until_ then
                h = h + (tonumber(_G.DodgeExtraHeight) or 45)
            end
        end
        return h
    end

    local function trigger(sec, why)
        local t = tick() + (sec or tonumber(_G.DodgeSeconds) or 1.2)
        if t > DG.until_ then DG.until_ = t end
        DG.status = why
    end

    -- quái / boss gần đó đang tung chiêu?
    local function enemyAttacking(hrp)
        local ef = workspace:FindFirstChild("Enemies")
        if not ef then return false end
        local checked = 0
        for _, m in ipairs(ef:GetChildren()) do
            local mh = m:FindFirstChild("HumanoidRootPart")
            if mh and (mh.Position - hrp.Position).Magnitude <= 60 then
                local hum = m:FindFirstChildOfClass("Humanoid")
                if hum and hum.Health > 0 then
                    local animator = hum:FindFirstChildOfClass("Animator")
                    if animator then
                        for _, tr in ipairs(animator:GetPlayingAnimationTracks()) do
                            if ACTION[tr.Priority] and not tr.Looped then return true, m end
                        end
                    end
                    checked = checked + 1
                    if checked >= 10 then break end
                end
            end
        end
        return false
    end

    _G.MHSpawn(function()
        while task.wait(0.15) do
            if _G.AutoDodge then
                pcall(function()
                    local char = LocalPlayer.Character
                    local hrp = char and char:FindFirstChild("HumanoidRootPart")
                    local hum = char and char:FindFirstChildOfClass("Humanoid")
                    if not hrp or not hum or hum.Health <= 0 then DG.lastHp = nil; DG.low = false; return end
                    local frac = hum.Health / math.max(hum.MaxHealth, 1)
                    -- máu thấp: lên cao tới khi hồi
                    if frac < 0.30 then DG.low = true elseif frac > 0.55 then DG.low = false end
                    -- mất máu đột ngột
                    if DG.lastHp and (DG.lastHp - hum.Health) >= hum.MaxHealth * 0.04 then
                        trigger(nil, "bị đánh trúng -> né")
                    end
                    DG.lastHp = hum.Health
                    -- quái đang ra chiêu
                    local atk, who = enemyAttacking(hrp)
                    if atk then trigger(0.8, "né chiêu " .. tostring(who and who.Name or "?")) end
                    if DG.low then DG.status = "máu thấp - đứng cao chờ hồi" end
                end)
            else
                DG.low = false; DG.until_ = 0; DG.lastHp = nil
            end
        end
    end)

    createToggleFeature(settingsPage, "AutoDodgeToggle", "Auto Dodge (Mob / Boss)",
        "Rise out of range when a mob/boss attacks, when you take damage, or when HP is low", 14, false, function(state)
        _G.AutoDodge = state
        if not state then DG.low = false; DG.until_ = 0 end
    end)
end)()

-- Vòng lặp riêng giúp Fast Attack không phụ thuộc FPS của Heartbeat.
_G.MHSpawn(function()
    while true do
        task.wait(FA.interval)
        if fastAttackEnabled then
            pcall(performFastAttackV3)
        end
    end
end)

-- =========================================================--
--      AUTO ELITE HUNTER (Sea 3) + THẺ TRẠNG THÁI SERVER     --
-- =========================================================--
-- Quy trình đúng (khớp cách game hoạt động):
--   1) CHỈ gọi CommF_("EliteHunter") khi CHƯA có quest Elite (spam remote khi đang có quest làm boss bị reset).
--   2) Có quest -> boss (Diablo / Urban / Deandre) nằm trong ReplicatedStorage cho tới khi tới gần.
--      -> bay tới vị trí đó, boss tải ra trong workspace.Enemies thì treo trên đầu & Fast Attack.
--   3) Boss chết -> quest tắt -> nhận quest mới.
function EH.findBoss()
    -- Ưu tiên boss đã xuất hiện thật trong Workspace.Enemies.
    -- Không bắt buộc tên phải khớp 100% vì một số server/executor có thể
    -- thêm hậu tố vào tên Model khi Elite vừa spawn.
    local ef = workspace:FindFirstChild("Enemies")
    if ef then
        local partial = nil

        for _, m in ipairs(ef:GetChildren()) do
            local hum = m:FindFirstChildOfClass("Humanoid")
            local hrp = m:FindFirstChild("HumanoidRootPart")

            if hum and hrp and hum.Health > 0 then
                local modelName = string.lower(tostring(m.Name))

                for _, n in ipairs(EH.names) do
                    local wanted = string.lower(tostring(n))

                    -- Khớp tuyệt đối được ưu tiên.
                    if m.Name == n then
                        return m, "live"
                    end

                    -- Hỗ trợ tên có hậu tố/format khác nhưng vẫn chứa tên Elite.
                    if not partial and string.find(modelName, wanted, 1, true) then
                        partial = m
                    end
                end
            end
        end

        if partial then
            return partial, "live"
        end
    end

    -- Boss chưa tải: chỉ tính là "đã spawn" khi đang có quest Elite.
    -- Kiểm tra cả model chính xác và model có tên chứa tên Elite.
    if EH.questActive() then
        for _, n in ipairs(EH.names) do
            local m = ReplicatedStorage:FindFirstChild(n)
            local mh = m and m:FindFirstChild("HumanoidRootPart")
            local mhum = m and m:FindFirstChildOfClass("Humanoid")
            if mh and (not mhum or mhum.Health > 0) then
                return m, "stored"
            end
        end

        for _, m in ipairs(ReplicatedStorage:GetChildren()) do
            local modelName = string.lower(tostring(m.Name))
            local mh = m:FindFirstChild("HumanoidRootPart")
            local mhum = m:FindFirstChildOfClass("Humanoid")
            if mh and (not mhum or mhum.Health > 0) then
                for _, n in ipairs(EH.names) do
                    if string.find(modelName, string.lower(tostring(n)), 1, true) then
                        return m, "stored"
                    end
                end
            end
        end
    end

    return nil, nil
end

-- Quest Elite đang hoạt động: thấy trên GUI, hoặc vừa nhận quest thành công (dự phòng khi không đọc được GUI)
function EH.questActive()
    local ok, has = pcall(function() return EH.questState() end)
    if ok and has then return true end
    return (tick() - (EH.questTakenAt or 0)) < 180
end

function EH.findNamed(name)
    local ef = workspace:FindFirstChild("Enemies")
    local live = false
    if ef then
        for _, m in ipairs(ef:GetChildren()) do
            local hum = m:FindFirstChildOfClass("Humanoid")
            if hum and hum.Health > 0 and string.find(string.lower(m.Name), string.lower(name), 1, true) then live = true break end
        end
    end
    local stored = ReplicatedStorage:FindFirstChild(name) ~= nil
    return live, stored
end

-- Đang có quest Elite chưa? (đọc GUI Main.Quest, tên boss nằm trong tiêu đề quest)
function EH.questState()
    local pg = LocalPlayer:FindFirstChild("PlayerGui")
    local main = pg and pg:FindFirstChild("Main")
    local q = main and main:FindFirstChild("Quest")
    if not q or not q.Visible then return false, nil end
    for _, d in ipairs(q:GetDescendants()) do
        if d:IsA("TextLabel") and d.Text ~= "" then
            local t = string.lower(d.Text)
            for _, n in ipairs(EH.names) do
                if string.find(t, string.lower(n), 1, true) then return true, n end
            end
        end
    end
    return false, nil
end

function EH.refreshInventory()
    EH.invAt = tick()
    local chalice, fist = false, false
    local function scan(c)
        if not c then return end
        for _, t in ipairs(c:GetDescendants()) do
            local n = string.lower(t.Name)
            if string.find(n, "god's chalice", 1, true) or string.find(n, "gods chalice", 1, true) then chalice = true end
            if string.find(n, "fist of darkness", 1, true) then fist = true end
        end
    end
    scan(LocalPlayer:FindFirstChild("Backpack")); scan(LocalPlayer.Character)
    local commF = getCommF()
    if commF then
        local ok, inv = pcall(function() return commF:InvokeServer("getInventory") end)
        if ok and type(inv) == "table" then
            EH.invOk = true
            for _, it in pairs(inv) do
                local n = type(it) == "table" and it.Name or nil
                if n == "God's Chalice" then chalice = true end
                if n == "Fist of Darkness" then fist = true end
            end
        end
    end
    EH.hasChalice, EH.hasFist = chalice, fist
end

-- QUÉT SERVER XEM ELITE (Diablo / Urban / Deandre) ĐÃ XUẤT HIỆN CHƯA.
-- Trả về: trạng thái, tên boss, khoảng cách (studs), nguồn ("live" / "stored" / "quest").
-- Trước đây chỉ báo "Sắp spawn" khi ĐÃ có quest nên Elite spawn rồi mà chưa nhận quest vẫn hiện "Chưa có".
-- Giờ quét độc lập với quest, theo 3 nguồn:
--   1) workspace.Enemies : boss đã tải trong map (sống).
--   2) ReplicatedStorage : boss đã spawn nhưng ở xa nên map chưa tải ra.
--   3) GUI quest         : đã nhận quest và tiêu đề có tên boss.
function EH.getEliteState()
    local function matches(name)
        local low = string.lower(tostring(name))
        for _, wanted in ipairs(EH.names) do
            local w = string.lower(wanted)
            if low == w or string.find(low, w, 1, true) then return true end
        end
        return false
    end

    local char = LocalPlayer.Character
    local myRoot = char and char:FindFirstChild("HumanoidRootPart")
    local function distTo(inst)
        if not myRoot or not inst then return nil end
        local ok, cf = pcall(function() return inst:GetPivot() end)
        if ok and cf then return (cf.Position - myRoot.Position).Magnitude end
        return nil
    end

    -- 1) Boss đã tải trong map
    local ef = workspace:FindFirstChild("Enemies")
    if ef then
        for _, m in ipairs(ef:GetChildren()) do
            if matches(m.Name) then
                local hum = m:FindFirstChildOfClass("Humanoid")
                local hrp = m:FindFirstChild("HumanoidRootPart")
                if hrp and (not hum or hum.Health > 0) then
                    return "Đã spawn", m.Name, distTo(m), "live"
                end
            end
        end
    end

    -- 2) Boss đã spawn nhưng chưa tải map (nằm trong ReplicatedStorage)
    for _, m in ipairs(ReplicatedStorage:GetChildren()) do
        if (m:IsA("Model") or m:IsA("BasePart")) and matches(m.Name) then
            local hum = m:FindFirstChildOfClass("Humanoid")
            local hrp = m:FindFirstChild("HumanoidRootPart")
            if hrp and (not hum or hum.Health > 0) then
                return "Đã spawn", m.Name, distTo(m), "stored"
            end
        end
    end

    -- 3) Đã nhận quest Elite
    local okQ, hasQ, qName = pcall(EH.questState)
    if okQ and hasQ then
        return "Đã nhận quest", qName, nil, "quest"
    end
    if (tick() - (EH.questTakenAt or 0)) < 180 then
        return "Đã nhận quest", nil, nil, "quest"
    end

    return "Chưa spawn", nil, nil, nil
end

function EH.getDarkbeardState()
    local ef = workspace:FindFirstChild("Enemies")
    if ef then
        for _, m in ipairs(ef:GetChildren()) do
            local n = string.lower(m.Name)
            if string.find(n, "darkbeard", 1, true) or string.find(n, "blackbeard", 1, true) or string.find(n, "dark beard", 1, true) then
                local hum = m:FindFirstChildOfClass("Humanoid")
                local hrp = m:FindFirstChild("HumanoidRootPart")
                if hrp and (not hum or hum.Health > 0) then
                    return "Đã spawn", m.Name
                end
            end
        end
    end
    for _, wanted in ipairs({"Darkbeard", "Blackbeard"}) do
        local m = ReplicatedStorage:FindFirstChild(wanted)
        if m and m:FindFirstChild("HumanoidRootPart") then
            return "Sắp spawn", wanted
        end
    end
    return "Chưa có", nil
end

function EH.getLastEliteKillText()
    if not EH.lastKillAt or EH.lastKillAt <= 0 then return "Chưa hạ Elite" end
    return "Hạ Elite gần nhất: " .. EH.hms(tick() - EH.lastKillAt) .. " trước"
end

function EH.fmt(t)
    t = math.max(0, math.floor(t))
    return string.format("%02d:%02d:%02d", math.floor(t / 3600), math.floor(t % 3600 / 60), t % 60)
end

-- Giữ nhân vật lơ lửng mỗi frame (noclip bật nên nếu không giữ sẽ rơi xuyên map)
RunService.Heartbeat:Connect(function()
    if not _G.EliteHunter then return end
    local char = LocalPlayer.Character
    local hrp = char and char:FindFirstChild("HumanoidRootPart")
    if not hrp then return end
    local boss = EH.hoverBoss
    if boss and boss.Parent then
        local bh = boss:FindFirstChild("HumanoidRootPart")
        if bh then
            local h = FA.hoverH()
            local pos = FA.getFarmPosition(bh, h)
            if (hrp.Position - pos).Magnitude <= 100 then
                hrp.CFrame = CFrame.new(pos)
                hrp.AssemblyLinearVelocity = Vector3.zero
                hrp.AssemblyAngularVelocity = Vector3.zero
            end
        end
    elseif EH.holdPos then
        hrp.CFrame = CFrame.new(EH.holdPos)
        hrp.AssemblyLinearVelocity = Vector3.zero
        hrp.AssemblyAngularVelocity = Vector3.zero
    end
end)

_G.MHSpawn(function()
    local lastQuest, lastProg = 0, 0
    while task.wait(0.2) do
        if _G.EliteHunter and World3 then
            pcall(function()
                local char = LocalPlayer.Character
                local hrp = char and char:FindFirstChild("HumanoidRootPart")
                local hum = char and char:FindFirstChildOfClass("Humanoid")
                if not hrp or not hum or hum.Health <= 0 then EH.hoverBoss = nil; EH.holdPos = nil; return end
                if not Q.SmartController.canRun("elite") then
                    _G.EliteBusy = false
                    EH.hoverBoss = nil; EH.holdPos = nil
                    EH.status = "Tạm dừng (" .. Q.SmartController.getStatus() .. ")"
                    if currentFlyTween then pcall(function() currentFlyTween:Cancel() end); currentFlyTween = nil end
                    return
                end

                local commF = getCommF()
                local boss, where = EH.findBoss()
                local hasQuest = EH.questState()
                EH.hasQuest = hasQuest

                if commF and tick() - lastProg >= 20 then
                    lastProg = tick()
                    local ok, reply = pcall(function() return commF:InvokeServer("EliteHunter", "Progress") end)
                    if ok and reply ~= nil then EH.progress = tostring(reply) end
                end

                -- ===== 1) Boss đã xuất hiện -> nhận diện ngay -> bay động -> đánh =====
                if boss and where == "live" then
                    local bh = boss:FindFirstChild("HumanoidRootPart")
                    local bHum = boss:FindFirstChildOfClass("Humanoid")

                    if bh and bHum and bHum.Health > 0 then
                        _G.EliteBusy = true
                        EH.wasLive = true
                        EH.holdPos = nil
                        EH.targetName = boss.Name
                        pcall(equipSelectedWeapon)
                        targetEnemy = boss

                        local h = FA.hoverH()
                        local targetPos = FA.getFarmPosition(bh, h)
                        local dist = (hrp.Position - targetPos).Magnitude
                        EH.targetDistance = dist

                        -- Khi Elite vừa spawn ở xa, luôn lấy vị trí boss mới nhất
                        -- thay vì khóa vào CFrame cũ.
                        if dist > 35 then
                            EH.hoverBoss = nil
                            EH.status = "Bay tới Elite " .. tostring(boss.Name) .. "... [" .. math.floor(dist) .. " studs]"

                            if currentFlyTween then
                                pcall(function() currentFlyTween:Cancel() end)
                                currentFlyTween = nil
                            end
                            EH.flyBoss = boss

                            if _G.FlyStraight then
                                _G.FlyStraight(
                                    function()
                                        if not boss.Parent then return nil end
                                        local root = boss:FindFirstChild("HumanoidRootPart")
                                        local liveHum = boss:FindFirstChildOfClass("Humanoid")
                                        if not root or not liveHum or liveHum.Health <= 0 then return nil end
                                        return FA.getFarmPosition(root, h)
                                    end,
                                    math.max(tonumber(flySpeed) or 190, 220),
                                    function()
                                        return _G.EliteHunter
                                            and boss.Parent ~= nil
                                            and bHum.Parent ~= nil
                                            and bHum.Health > 0
                                            and not _G.FruitPickupBusy
                                            and not _G.PirateRaidBusy
                                    end,
                                    22
                                )
                            else
                                -- Fallback cho bản cũ nếu FlyStraight chưa tồn tại.
                                local fresh = boss:FindFirstChild("HumanoidRootPart")
                                if fresh then
                                    currentFlyTween = TweenService:Create(
                                        hrp,
                                        TweenInfo.new(math.max(0.15, dist / math.max(tonumber(flySpeed) or 190, 1)), Enum.EasingStyle.Linear),
                                        {CFrame = CFrame.new(FA.getFarmPosition(fresh, h))}
                                    )
                                    currentFlyTween:Play()
                                end
                            end
                        else
                            if currentFlyTween then
                                pcall(function() currentFlyTween:Cancel() end)
                                currentFlyTween = nil
                            end
                            EH.flyBoss = nil
                            EH.hoverBoss = boss
                            EH.status = "Đang đánh " .. tostring(boss.Name) .. " [" .. math.floor(dist) .. " studs]"
                        end

                        return
                    end
                end

                -- Boss vừa chết / biến mất
                if EH.wasLive then
                    EH.wasLive = false
                    EH.lastKillAt = tick()
                    targetEnemy = nil
                    EH.flyBoss = nil
                    EH.hoverBoss = nil
                    EH.questTakenAt = 0
                    EH.targetName = "-"
                    EH.targetDistance = 0
                    EH.status = "Elite đã bị hạ - đang tìm Elite tiếp theo..."
                    if currentFlyTween then currentFlyTween:Cancel(); currentFlyTween = nil end
                    lastQuest = 0
                end

                -- ===== 2) Boss chưa tải (nằm trong ReplicatedStorage) -> bay tới =====
                if boss and where == "stored" then
                    _G.EliteBusy = true
                    EH.hoverBoss = nil
                    EH.holdPos = nil
                    EH.status = "Bay tới " .. boss.Name .. " để boss xuất hiện..."
                    local bpos = boss.HumanoidRootPart.Position + Vector3.new(0, 35, 0)
                    _G.MHSpawn(function() pcall(function() LocalPlayer:RequestStreamAroundAsync(bpos) end) end)
                    flyTo(CFrame.new(bpos), flySpeed, function()
                        if not _G.EliteHunter then return false end
                        local _, w = EH.findBoss()
                        return w == "stored"
                    end)
                    EH.holdPos = bpos
                    return
                end

                -- ===== 3) Chưa có boss: nhận quest (chỉ khi CHƯA có quest Elite) =====
                _G.EliteBusy = false
                EH.hoverBoss = nil
                if not EH.holdPos then EH.holdPos = hrp.Position end

                if hasQuest then
                    EH.status = "Đã có quest Elite - đứng chờ, boss spawn sẽ tự bay tới đánh"
                elseif commF and tick() - lastQuest >= 6 then
                    lastQuest = tick()
                    local ok, reply = pcall(function() return commF:InvokeServer("EliteHunter") end)
                    if ok then
                        EH.lastReply = tostring(reply)
                        local low = string.lower(EH.lastReply)
                        if string.find(low, "come back", 1, true) or string.find(low, "nothing", 1, true) then
                            EH.status = "Chưa có Elite mới (hồi chiêu) - đang chờ & thử lại..."
                        else
                            EH.questTakenAt = tick()
                            EH.status = "Đã nhận quest Elite - chờ boss spawn..."
                        end
                    else
                        EH.status = "Lỗi gọi EliteHunter (kiểm tra Sea 3)"
                    end
                elseif not hasQuest then
                    EH.status = "Chờ gọi lại quest Elite... (" .. string.sub(tostring(EH.lastReply), 1, 45) .. ")"
                end
            end)
        else
            if _G.EliteBusy then _G.EliteBusy = false end
            EH.hoverBoss = nil
            EH.holdPos = nil
        end
    end
end)

-- Đếm "mắt" tượng chim ở Tiki Outpost (Tyrant of the Skies): đếm phần tử tên có "eye" đang đỏ.
-- LƯU Ý: đây là cách dò theo tên/màu, nếu game đổi cấu trúc sẽ hiện "? Eyes".
function EH.countEyes()
    local map = workspace:FindFirstChild("Map")
    local tiki = map and (map:FindFirstChild("TikiOutpost") or map:FindFirstChild("Tiki Outpost"))
    if not tiki then return nil end
    local lit, total = 0, 0
    for _, d in ipairs(tiki:GetDescendants()) do
        if d:IsA("BasePart") and string.find(string.lower(d.Name), "eye", 1, true) then
            total = total + 1
            local c = d.Color
            if c.R > 0.6 and c.G < 0.4 and c.B < 0.4 then lit = lit + 1 end
        end
    end
    if total == 0 then return nil end
    return lit, total
end

function EH.hms(t)
    t = math.max(0, math.floor(t))
    return string.format("%dh %dm %ds", math.floor(t / 3600), math.floor(t % 3600 / 60), t % 60)
end

-- Đã bỏ vòng lặp cập nhật trạng thái riêng của TAB Boss.

-- =========================================================--
--   AUTO FARM + TRIỆU HỒI TYRANT OF THE SKIES (Sea 3, Tiki Outpost)
-- =========================================================--
-- Cơ chế game: 2 tượng chim ở Tiki Outpost có 4 mắt. Mỗi mắt cần ~75 quái Tiki Outpost bị hạ (tổng ~300, hạ quái
-- mỗi bên đảo thắp 1 tượng; người chơi khác trong server cũng được tính). Đủ 4 mắt đỏ -> đập các BÌNH đất sét quanh
-- khu tượng -> Tyrant of the Skies (lv 2600, luôn bay trên không) xuất hiện.
-- Script: farm quái luân phiên 2 bên đảo -> khi đủ mắt (hoặc ước lượng đủ số quái) chuyển sang đập bình -> đánh boss.
-- LƯU Ý: số mắt đọc theo tên/màu (có thể không chính xác), tên bình/toạ độ có thể lệch nếu game đổi -> xem thanh trạng thái.
TY.SIDE_A = Vector3.new(-16550, 85, -230)   -- Isle Outlaw / Island Boy
TY.SIDE_B = Vector3.new(-16350, 90, 1100)   -- Sun-kissed Warrior / Isle Champion
TY.NAMES  = {
    [1] = {"isle outlaw", "island boy"},
    [2] = {"sun-kissed warrior", "isle champion"},
}
TY.EXTRA  = {"serpent hunter", "skull slayer"}   -- quái nhiệm vụ 3 của Tiki Outpost (cũng tính vào bộ đếm)

function TY.findBoss()
    local ef = workspace:FindFirstChild("Enemies")
    if not ef then return nil end
    for _, m in ipairs(ef:GetChildren()) do
        if string.find(string.lower(m.Name), "tyrant", 1, true) then
            local hum = m:FindFirstChildOfClass("Humanoid")
            local hrp = m:FindFirstChild("HumanoidRootPart")
            if hum and hrp and hum.Health > 0 then return m end
        end
    end
    return nil
end

function TY.tikiModel()
    local map = workspace:FindFirstChild("Map")
    return map and (map:FindFirstChild("TikiOutpost") or map:FindFirstChild("Tiki Outpost"))
end

-- Tìm các bình đất sét (đập để triệu hồi). Dò theo tên: vase / jar / urn / pot / clay.
function TY.getVases(myPos)
    if tick() - TY.vaseAt < 4 and #TY.vases > 0 then return TY.vases end
    TY.vaseAt = tick()
    local list = {}
    local tiki = TY.tikiModel()
    if tiki then
        for _, d in ipairs(tiki:GetDescendants()) do
            if d:IsA("BasePart") or d:IsA("Model") then
                local n = string.lower(d.Name)
                if string.find(n, "vase", 1, true) or string.find(n, "jar", 1, true) or string.find(n, "urn", 1, true)
                    or string.find(n, "clay", 1, true) or n == "pot" or string.find(n, "^pot[%s_%d]") or string.find(n, "[%s_]pot$") then
                    local part = d:IsA("BasePart") and d or (d.PrimaryPart or d:FindFirstChildWhichIsA("BasePart"))
                    if part and not (d:IsA("BasePart") and d.Parent and d.Parent:IsA("Model") and string.find(string.lower(d.Parent.Name), "vase", 1, true)) then
                        list[#list + 1] = part
                    end
                end
            end
        end
    end
    table.sort(list, function(a, b) return (a.Position - myPos).Magnitude < (b.Position - myPos).Magnitude end)
    TY.vases = list
    return list
end

-- Di chuyển mượt (giống Elite): bám mục tiêu > bay tới điểm > giữ vị trí
RunService.Heartbeat:Connect(function(dt)
    if not (_G.TyrantFarm or _G.TyrantSummon) then return end
    local char = LocalPlayer.Character
    local hrp = char and char:FindFirstChild("HumanoidRootPart")
    if not hrp then return end
    local goal
    local m = TY.hover
    if m and m.Parent then
        local mh = m:FindFirstChild("HumanoidRootPart")
        if mh then
            local h = FA.hoverH()
            goal = FA.getFarmPosition(mh, h)
        end
    end
    goal = goal or TY.goal or TY.hold
    if not goal then return end
    local cur = hrp.Position
    local delta = goal - cur
    local dist = delta.Magnitude
    local newPos
    if dist <= 1.5 then newPos = goal
    else newPos = cur + delta.Unit * math.min(dist, (flySpeed or 190) * math.min(dt, 0.05)) end
    hrp.CFrame = (hrp.CFrame - hrp.CFrame.Position) + newPos
    hrp.AssemblyLinearVelocity = Vector3.zero
    hrp.AssemblyAngularVelocity = Vector3.zero
end)

function TY.swing(char)
    local tool = char:FindFirstChildOfClass("Tool")
    if tool then
        local hrp = char:FindFirstChild("HumanoidRootPart")
        local m = (TY.hover and TY.hover.Parent and TY.hover) or (TY.curMob and TY.curMob.Parent and TY.curMob)
        local mh = m and m:FindFirstChild("HumanoidRootPart")
        if FA.fruitM1(tool, hrp, mh and mh.Position) then return end  -- trái ác quỷ: M1 ảo, không click màn hình
        if FA.isGunTool(tool) then
            -- súng: chỉ bắn bằng remote (M1 ảo), tuyệt đối không click màn hình
            if mh then FA.gunM1(tool, hrp, {{model = m, hrp = mh}}) end
            return
        end
        pcall(function() tool:Activate() end)
        return   -- đã có tool: không cần VirtualUser click thêm
    end
    if okVU and VirtualUser then
        pcall(function() VirtualUser:CaptureController(); VirtualUser:ClickButton1(Vector2.new(800, 800)) end)
    end
end

function TY.doFarm(hrp, char)
    if getLevel() < 2450 then TY.status = "Cần level 2450+ để farm quái Tiki Outpost" end
    -- ghi nhận quái vừa hạ
    if TY.curMob then
        local hum = TY.curMob:FindFirstChildOfClass("Humanoid")
        if not TY.curMob.Parent or not hum or hum.Health <= 0 then
            TY.kills = TY.kills + 1
            TY.sideKills = TY.sideKills + 1
            TY.curMob = nil
        end
    end
    -- mỗi bên ~150 quái (2 mắt x 75) rồi đổi sang bên kia
    if TY.sideKills >= 150 then
        TY.side = (TY.side == 1) and 2 or 1
        TY.sideKills = 0
    end
    local anchor = (TY.side == 1) and TY.SIDE_A or TY.SIDE_B
    local best, bestD = nil, math.huge
    local ef = workspace:FindFirstChild("Enemies")
    if ef then
        for _, m in ipairs(ef:GetChildren()) do
            local hum = m:FindFirstChildOfClass("Humanoid")
            local mh = m:FindFirstChild("HumanoidRootPart")
            if hum and mh and hum.Health > 0 and (mh.Position - anchor).Magnitude <= 750 then
                local low = string.lower(m.Name)
                local ok = false
                for _, n in ipairs(TY.NAMES[TY.side]) do if string.find(low, n, 1, true) then ok = true end end
                for _, n in ipairs(TY.EXTRA) do if string.find(low, n, 1, true) then ok = true end end
                if ok then
                    local d = (mh.Position - hrp.Position).Magnitude
                    if d < bestD then best, bestD = m, d end
                end
            end
        end
    end
    if best then
        TY.curMob = best
        targetEnemy = best
        TY.hover = best
        TY.goal = nil
        TY.hold = nil
        TY.status = "Farm quái " .. best.Name .. " (bên " .. (TY.side == 1 and "A" or "B") .. ", " .. TY.sideKills .. "/150)"
    else
        TY.hover = nil
        targetEnemy = nil
        local first = TY.NAMES[TY.side][1]
        local spawnPos = GetQuestMobSpawn and GetQuestMobSpawn(first, anchor) or anchor
        TY.goal = (spawnPos or anchor) + Vector3.new(0, 35, 0)
        TY.status = "Bay tới khu quái bên " .. (TY.side == 1 and "A" or "B") .. " chờ quái spawn..."
    end
end

function TY.doSummon(hrp, char)
    TY.hover = nil
    targetEnemy = nil
    TY.skillNow = false
    local vases = TY.getVases(hrp.Position)
    local target
    for _, v in ipairs(vases) do
        if v.Parent and (TY.vaseTry[v] or 0) < 14 then target = v break end
    end
    if not target then
        local tiki = TY.tikiModel()
        local center
        if tiki then
            local ok, cf = pcall(function() return tiki:GetPivot() end)
            if ok and cf then center = cf.Position end
        end
        TY.goal = (center or TY.SIDE_B) + Vector3.new(0, 60, 0)
        TY.status = (#vases == 0) and "Không thấy bình ở Tiki Outpost - đang chờ boss..." or "Đã đập hết bình - chờ Tyrant xuất hiện..."
        return
    end
    TY.goal = target.Position + Vector3.new(0, 5, 0)
    local d = (hrp.Position - target.Position).Magnitude
    TY.skillNow = (d <= 40)   -- tab Skills tự dùng kỹ năng võ/kiếm/trái/súng khi ở gần bình
    if d <= 14 then
        TY.status = "Đang đập bình triệu hồi (" .. tostring(target.Name) .. ")"
        TY.vaseTry[target] = (TY.vaseTry[target] or 0) + 1
        TY.swing(char)
        local model = target.Parent
        if RegisterHit then
            pcall(FA.sendHit, { { model = model, hrp = target } }, { { model, target } })
        end
    else
        TY.status = "Bay tới bình gần nhất..."
    end
end

_G.MHSpawn(function()
    while task.wait(0.2) do
        if (_G.TyrantFarm or _G.TyrantSummon) and World3 then
            pcall(function()
                local char = LocalPlayer.Character
                local hrp = char and char:FindFirstChild("HumanoidRootPart")
                local hum = char and char:FindFirstChildOfClass("Humanoid")
                if not hrp or not hum or hum.Health <= 0 then TY.hover = nil; TY.goal = nil; TY.hold = nil; return end
                if not Q.SmartController.canRun("tyrant") then
                    TY.hover = nil; TY.goal = nil; TY.hold = nil
                    TY.status = "Tạm dừng (" .. Q.SmartController.getStatus() .. ")"
                    if currentFlyTween then pcall(function() currentFlyTween:Cancel() end); currentFlyTween = nil end
                    return
                end
                if currentFlyTween then currentFlyTween:Cancel(); currentFlyTween = nil end
                pcall(equipSelectedWeapon)

                -- đọc số mắt (dò theo tên/màu, có thể là nil)
                local okE, lit, total = pcall(EH.countEyes)
                if okE then TY.eyeLit, TY.eyeTotal = lit, total else TY.eyeLit, TY.eyeTotal = nil, nil end

                -- Boss đã xuất hiện -> đánh
                local boss = TY.findBoss()
                if boss then
                    TY.bossSeen = true
                    TY.hover = boss; TY.goal = nil; TY.hold = nil
                    targetEnemy = boss
                    TY.status = "Fighting Tyrant of the Skies"
                    return
                end
                if TY.bossSeen then
                    TY.bossSeen = false
                    TY.hover = nil; targetEnemy = nil
                    TY.kills = 0; TY.sideKills = 0; TY.phase = "farm"; TY.vaseTry = {}
                    TY.status = "Tyrant of the Skies defeated"
                    -- Hạ boss xong thì dừng hẳn, không quay lại farm quái để triệu Tyrant lần nữa.
                    _G.TyrantFarm = false
                    _G.TyrantSummon = false
                    TY.goal = nil; TY.hold = nil; TY.skillNow = false
                    for _, id in ipairs({"AutoTyrantFarmToggle", "AutoTyrantSummonToggle"}) do
                        if toggleUpdateFuncs[id] then pcall(toggleUpdateFuncs[id], false) end
                    end
                    pcall(stopAllFlying)
                    return
                end

                -- Chọn giai đoạn
                if _G.TyrantSummon and not _G.TyrantFarm then
                    TY.phase = "summon"
                elseif TY.phase == "farm" then
                    if (TY.eyeLit and TY.eyeLit >= 4) or TY.kills >= 330 then
                        TY.phase = "summon"; TY.phaseAt = tick(); TY.vaseTry = {}; TY.vaseAt = 0
                    end
                elseif TY.phase == "summon" and tick() - TY.phaseAt > 150 then
                    -- đập bình 150s mà boss chưa ra -> quay lại farm thêm quái
                    TY.phase = "farm"; TY.kills = 0; TY.sideKills = 0
                end

                if TY.phase == "summon" then TY.doSummon(hrp, char) else TY.doFarm(hrp, char) end
            end)
        else
            TY.hover = nil; TY.goal = nil; TY.hold = nil
        end
    end
end)

-- [MỚI] AUTO UNLOCK SEA (A-Z): tự cày level + làm nhiệm vụ để lên Sea 2 (Second Sea) hoặc Sea 3 (Third Sea).
--   Sea 1 -> Sea 2: cần Lv 700. Farm level -> nhận Key từ Detective -> mở cửa Ice Castle -> hạ Ice Admiral -> TravelDressrosa.
--   Sea 2 -> Sea 3: cần Lv 1500. Farm level -> ZQuestProgress Begin -> hạ Don Swan -> TravelZou.
-- LƯU Ý: tên remote / toạ độ lấy theo các script cộng đồng, có thể lệch theo bản game -> xem trạng thái trong console / thông báo.
;(function()
    local SEA = { status = "Disabled", phase = "", startedFarm = false, hover = nil, goal = nil,
                  lastTravel = 0, lastQuest = 0, bossSeen = false, bossName = nil, lastNotify = "" }
    _G.MHSea = SEA

    local ICE_DOOR   = Vector3.new(1347.7, 37.4, -1325.6)   -- cửa Ice Castle (dùng Key)
    local ICE_ROOM   = Vector3.new(1266.1, 30.0, -1359.0)   -- phòng Ice Admiral (gần đúng)
    local SWAN_POS   = Vector3.new(2286.0, 15.0, 863.0)     -- phòng Don Swan (Kingdom of Rose)
    local LEVEL_NEED = World1 and 700 or 1500

    local function say(msg)
        SEA.status = msg
        if msg ~= SEA.lastNotify then
            SEA.lastNotify = msg
            print("[MinhHub][Sea] " .. msg)
            pcall(function()
                game:GetService("StarterGui"):SetCore("SendNotification", { Title = "Auto Unlock Sea", Text = msg, Duration = 4 })
            end)
        end
    end

    local function findBoss(name)
        local ef = workspace:FindFirstChild("Enemies")
        if not ef then return nil end
        for _, m in ipairs(ef:GetChildren()) do
            if string.find(string.lower(m.Name), string.lower(name), 1, true) then
                local hum = m:FindFirstChildOfClass("Humanoid")
                local hrp = m:FindFirstChild("HumanoidRootPart")
                if hum and hrp and hum.Health > 0 then return m end
            end
        end
        return nil
    end

    local function findTool(name)
        for _, c in ipairs({LocalPlayer.Character, LocalPlayer.Backpack}) do
            local t = c and c:FindFirstChild(name)
            if t then return t end
        end
        return nil
    end

    local function setFarm(on)
        if on then
            selectedFarmTarget = "Auto Level"
            autoQuestEnabled = true
            pcall(function() farmDropdownLabel.Text = "Target: Auto Level" end)
            if not autoFarmEnabled then
                autoFarmEnabled = true
                SEA.startedFarm = true
                if toggleUpdateFuncs["AutoFarmTargetToggle"] then pcall(toggleUpdateFuncs["AutoFarmTargetToggle"], true) end
            end
        else
            if autoFarmEnabled then
                autoFarmEnabled = false
                if toggleUpdateFuncs["AutoFarmTargetToggle"] then pcall(toggleUpdateFuncs["AutoFarmTargetToggle"], false) end
            end
        end
    end

    local function invoke(...)
        local commF = getCommF()
        if not commF then return nil end
        local args = table.pack(...)
        local ok, res = pcall(function() return commF:InvokeServer(table.unpack(args, 1, args.n)) end)
        return ok and res or nil
    end

    -- Bám mục tiêu / bay tới điểm (cùng kiểu Tyrant)
    RunService.Heartbeat:Connect(function(dt)
        if not _G.AutoUnlockSeaBusy then return end
        local char = LocalPlayer.Character
        local hrp = char and char:FindFirstChild("HumanoidRootPart")
        if not hrp then return end
        local goal
        local m = SEA.hover
        if m and m.Parent then
            local mh = m:FindFirstChild("HumanoidRootPart")
            if mh then goal = FA.getFarmPosition(mh, FA.hoverH()) end
        end
        goal = goal or SEA.goal
        if not goal then return end
        local cur = hrp.Position
        local delta = goal - cur
        local dist = delta.Magnitude
        local newPos
        if dist <= 1.5 then newPos = goal
        else newPos = cur + delta.Unit * math.min(dist, (flySpeed or 190) * math.min(dt, 0.05)) end
        hrp.CFrame = (hrp.CFrame - hrp.CFrame.Position) + newPos
        hrp.AssemblyLinearVelocity = Vector3.zero
        hrp.AssemblyAngularVelocity = Vector3.zero
    end)

    local function fightBoss(boss, label)
        SEA.hover = boss; SEA.goal = nil
        targetEnemy = boss
        SEA.bossSeen = true
        say("Fighting " .. label)
    end

    local function step()
        local char = LocalPlayer.Character
        local hrp = char and char:FindFirstChild("HumanoidRootPart")
        local hum = char and char:FindFirstChildOfClass("Humanoid")
        if not hrp or not hum or hum.Health <= 0 then SEA.hover = nil; SEA.goal = nil; return end

        if World3 then
            say("Bạn đã ở Sea 3 (Third Sea) - không còn sea để mở khoá")
            _G.AutoUnlockSea = false
            if toggleUpdateFuncs["AutoUnlockSeaToggle"] then pcall(toggleUpdateFuncs["AutoUnlockSeaToggle"], false) end
            return
        end

        local lvl = getLevel()
        local target = World1 and "Sea 2" or "Sea 3"

        -- 1) Chưa đủ level -> dùng Auto Farm Level có sẵn
        if lvl < LEVEL_NEED then
            _G.AutoUnlockSeaBusy = false
            SEA.hover = nil; SEA.goal = nil
            setFarm(true)
            say("Cày level " .. tostring(lvl) .. "/" .. LEVEL_NEED .. " để lên " .. target)
            return
        end

        -- 2) Đủ level -> tắt farm thường, làm nhiệm vụ mở sea
        setFarm(false)
        _G.AutoUnlockSeaBusy = true
        pcall(equipSelectedWeapon)
        if currentFlyTween then pcall(function() currentFlyTween:Cancel() end); currentFlyTween = nil end

        -- thử dịch chuyển ngay (nếu nhiệm vụ đã xong từ trước hoặc vừa xong)
        if tick() - SEA.lastTravel > 8 and (SEA.bossSeen or SEA.tried) then
            SEA.lastTravel = tick()
            say("Thử dịch chuyển sang " .. target .. "...")
            if World1 then invoke("DressrosaQuestProgress", "Dressrosa"); invoke("TravelDressrosa")
            else invoke("TravelZou") end
        end

        if World1 then
            -- Ice Admiral đang sống -> đánh
            local boss = findBoss("ice admiral")
            if boss and not string.find(string.lower(boss.Name), "awakened", 1, true) then
                fightBoss(boss, "Ice Admiral"); return
            end
            SEA.hover = nil; targetEnemy = nil
            if SEA.bossSeen then
                -- boss vừa chết -> nhận thưởng / dịch chuyển
                SEA.bossSeen = false; SEA.tried = true; SEA.lastTravel = 0
                say("Đã hạ Ice Admiral - dịch chuyển sang Sea 2")
                return
            end
            -- lấy Key từ Detective
            if not findTool("Key") and tick() - SEA.lastQuest > 6 then
                SEA.lastQuest = tick()
                say("Nhận Key từ Detective...")
                invoke("DressrosaQuestProgress", "Detective")
            end
            local key = findTool("Key")
            if key then
                if key.Parent ~= char then pcall(function() hum:EquipTool(key) end) end
                if (hrp.Position - ICE_DOOR).Magnitude > 12 then
                    SEA.goal = ICE_DOOR + Vector3.new(0, 3, 0)
                    say("Bay tới cửa Ice Castle với Key...")
                else
                    SEA.goal = ICE_ROOM + Vector3.new(0, 20, 0)
                    SEA.tried = true
                    say("Mở cửa, chờ Ice Admiral xuất hiện...")
                end
            else
                SEA.goal = nil
                SEA.tried = true
                say("Chưa có Key - thử dịch chuyển / chờ Detective...")
            end
        else
            -- Sea 2 -> Sea 3: Don Swan
            local boss = findBoss("don swan")
            if boss then fightBoss(boss, "Don Swan"); return end
            SEA.hover = nil; targetEnemy = nil
            if SEA.bossSeen then
                SEA.bossSeen = false; SEA.tried = true; SEA.lastTravel = 0
                say("Đã hạ Don Swan - dịch chuyển sang Sea 3")
                return
            end
            if tick() - SEA.lastQuest > 8 then
                SEA.lastQuest = tick()
                local chk = invoke("ZQuestProgress", "Check")
                if chk == 0 or chk == nil then invoke("ZQuestProgress", "Begin") end
                SEA.tried = true
            end
            _G.MHSpawn(function() pcall(function() LocalPlayer:RequestStreamAroundAsync(SWAN_POS) end) end)
            SEA.goal = SWAN_POS + Vector3.new(0, 25, 0)
            say("Bay tới phòng Don Swan...")
        end
    end

    _G.MHSpawn(function()
        while task.wait(0.3) do
            if _G.AutoUnlockSea then
                pcall(step)
            else
                _G.AutoUnlockSeaBusy = false
                SEA.hover = nil; SEA.goal = nil
            end
        end
    end)

    createToggleFeature(farmPage, "AutoUnlockSeaToggle", "Auto Unlock Next Sea (A-Z)",
        "Auto level to 700/1500, do the quest, beat the boss and travel to Sea 2 / Sea 3", 36, false, function(state)
        _G.AutoUnlockSea = state
        if state then
            SEA.bossSeen = false; SEA.tried = false; SEA.lastTravel = 0; SEA.lastQuest = 0
            for _, id in ipairs({"AutoFarmMaterialToggle", "AutoFarmBossToggle", "AutoEliteHunterToggle"}) do
                if toggleUpdateFuncs[id] then pcall(toggleUpdateFuncs[id], false) end
            end
            autoFarmMaterialEnabled = false
                else
            _G.AutoUnlockSeaBusy = false
            SEA.hover = nil; SEA.goal = nil
            targetEnemy = nil
            SEA.status = "Disabled"
            if SEA.startedFarm then setFarm(false); SEA.startedFarm = false end
            stopAllFlying()
        end
    end)
end)()

-- TỰ ĐỘNG BẬT FAST ATTACK: mỗi lần bắt đầu farm (tắt -> bật) sẽ tự bật lại Fast Attack.
-- Sau đó bạn vẫn có thể tắt tay trong menu mà không bị ép bật lại.
_G.MHSpawn(function()
    while true do
        task.wait(0.5)
        local farming = FA.isFarming()
        if FA.auto and farming and not FA.wasFarming then
            fastAttackEnabled = true
        end
        FA.wasFarming = farming
    end
end)

-- LOGIC AUTO FARM PIRATE RAID (SEA 3 - CASTLE ON THE SEA)
-- Pirate Raid: sự kiện chỉ có ở Sea 3, cứ 75 phút hải tặc (quái Sea 1/2) kéo tới sân Castle on the Sea; đánh hết sẽ có
-- 1 con "trâu" cuối, ai tung đòn kết liễu nhận 1 Trái Ác Quỷ ngẫu nhiên, ai hạ >= 1 hải tặc nhận 100 Fragments.
-- Lâu đài không có quái thường trú nên MỌI quái trong workspace.Enemies nằm gần lâu đài chính là hải tặc của sự kiện.
-- Cách chạy:
--   * Nghe thông báo "Pirates have been spotted approaching the castle!" -> bay thẳng tới lâu đài chờ sẵn.
--   * Có hải tặc -> tạm dừng các chế độ farm khác, bay thẳng tới con gần nhất, treo trên đầu và đánh bằng Fast Attack.
--     Hết hải tặc vẫn chờ 25 giây vì con cuối chỉ xuất hiện sau khi dọn xong đợt đầu.
--   * Kết thúc -> trả quyền điều khiển, Auto Farm thường tự chạy lại.
;(function()
    local CASTLE_FALLBACK = Vector3.new(-5278, 314, -2898)  -- giữa sân lâu đài và khu nút Raid (gần đúng)
    local GRACE_SECONDS   = 25
    local ARM_SECONDS     = 600

    local armedUntil  = 0
    local lastSeen    = 0
    local engaged     = false
    local lastHoldPos = nil
    local statusText  = "Disabled"

    local function setStatus(t)
        _G.PirateRaidStatus = t
        if t ~= statusText then
            statusText = t
            if _G.PirateRaidDebug then print("[PirateRaid]", t) end
        end
    end

    -- Tâm lâu đài: lấy từ Map["Boat Castle"] nếu hợp lý, không thì dùng toạ độ dự phòng
    local function castleCenter()
        local map = workspace:FindFirstChild("Map")
        local castle = map and map:FindFirstChild("Boat Castle")
        if castle then
            local ok, cf = pcall(function() return castle:GetPivot() end)
            if ok and cf and (cf.Position - CASTLE_FALLBACK).Magnitude < 1500 then return cf.Position end
        end
        return CASTLE_FALLBACK
    end

    -- Hải tặc đang sống quanh lâu đài (bỏ qua boss rip_indra vì phải đánh theo đội)
    local function pirates(center)
        local list = {}
        local folder = workspace:FindFirstChild("Enemies")
        if not folder then return list end
        local radius = tonumber(_G.PirateRaidRadius) or 900
        for _, m in ipairs(folder:GetChildren()) do
            local hum = m:FindFirstChildOfClass("Humanoid")
            local hrp = m:FindFirstChild("HumanoidRootPart")
            if hum and hrp and hum.Health > 0 and not string.find(string.lower(m.Name), "indra", 1, true)
                and (hrp.Position - center).Magnitude <= radius then
                list[#list + 1] = { model = m, hrp = hrp, hum = hum }
            end
        end
        return list
    end

    -- Nghe thông báo bắt đầu sự kiện (nếu game đưa vào GUI hoặc chat hệ thống)
    local function onText(t)
        if type(t) ~= "string" then return end
        local l = string.lower(t)
        if string.find(l, "pirates have been spotted", 1, true) or string.find(l, "raiding castle on the sea", 1, true) then
            armedUntil = tick() + ARM_SECONDS
            if _G.PirateRaidDebug then print("[PirateRaid] Nghe thấy thông báo Pirate Raid") end
        end
    end
    pcall(function()
        local pg = LocalPlayer:WaitForChild("PlayerGui", 10)
        if pg then
            pg.DescendantAdded:Connect(function(d)
                if d:IsA("TextLabel") then
                    onText(d.Text)
                    d:GetPropertyChangedSignal("Text"):Connect(function() onText(d.Text) end)
                end
            end)
        end
    end)
    pcall(function()
        local tcs = game:GetService("TextChatService")
        tcs.MessageReceived:Connect(function(msg) onText(msg.Text) end)
    end)

    local function release()
        _G.PirateRaidBusy = false
        engaged = false
        targetEnemy = nil
        pcall(stopAllFlying)
        pcall(function()
            local c = LocalPlayer.Character
            if c then
                for _, part in ipairs(c:GetChildren()) do
                    if part:IsA("BasePart") then part.CanCollide = true end
                end
            end
        end)
    end

    local function pirateBusy()
        return _G.BuyMeleeActive == true or _G.FruitPickupBusy == true
            or not Q.SmartController.canRun("pirate")
    end

    local function wanted()
        return _G.PirateRaidFarm and not pirateBusy()
    end

    _G.MHSpawn(function()
    while task.wait(0.05) do
        if not _G.PirateRaidFarm then
            if engaged or _G.PirateRaidBusy then release() end
            setStatus("Disabled")
        elseif not World3 then
            setStatus("⚠️ Pirate Raid chỉ có ở Sea 3")
        elseif pirateBusy() then
            if engaged then release() end
        else
            local ok, err = pcall(function()
                local char = LocalPlayer.Character
                local hrp = char and char:FindFirstChild("HumanoidRootPart")
                local hum = char and char:FindFirstChildOfClass("Humanoid")
                if not hrp or not hum or hum.Health <= 0 then return end

                local center = castleCenter()
                local list = pirates(center)

                if #list > 0 then
                    lastSeen = tick()
                    if not engaged then engaged = true; _G.PirateRaidBusy = true end

                    -- Mục tiêu: hải tặc gần nhân vật nhất
                    local best, bestD
                    for _, e in ipairs(list) do
                        local d = (e.hrp.Position - hrp.Position).Magnitude
                        if not bestD or d < bestD then best, bestD = e, d end
                    end
                    targetEnemy = best.model  -- Fast Attack dùng mục tiêu này làm mục tiêu chính

                    pcall(equipSelectedWeapon)
                    local height = FA.hoverH()
                    local function above() return FA.getFarmPosition(best.hrp, height) end
                    setStatus(string.format("⚔️ Fighting pirates: %d con còn lại (%s)", #list, best.model.Name))

                    if (hrp.Position - above()).Magnitude > 120 then
                        -- bay THẲNG tới trên đầu mục tiêu
                        _G.FlyStraight(function()
                            return (best.hrp.Parent and best.hum.Health > 0) and above() or nil
                        end, tonumber(_G.PirateRaidSpeed) or 300, function()
                            return wanted() and best.hum.Health > 0
                        end, 25)
                    else
                        -- treo trên đầu mục tiêu (giống các chế độ farm khác)
                        hrp.CFrame = CFrame.new(above())
                        hrp.AssemblyLinearVelocity  = Vector3.zero
                        hrp.AssemblyAngularVelocity = Vector3.zero
                        lastHoldPos = above()
                    end

                    if not fastAttackEnabled then
                        local tool = char:FindFirstChildOfClass("Tool")
                        if tool and not FA.fruitM1(tool, hrp, best.hrp.Position) and not FA.gunM1(tool, hrp, {best})
                            and not FA.isGunTool(tool) then
                            pcall(function() tool:Activate() end)
                        end
                    end

                elseif engaged and tick() - lastSeen < GRACE_SECONDS then
                    -- Hết quái nhưng con "trâu" cuối có thể chưa xuất hiện -> chờ tại chỗ
                    setStatus(string.format("⏳ Chờ con cuối xuất hiện... (%ds)", math.ceil(GRACE_SECONDS - (tick() - lastSeen))))
                    if lastHoldPos then
                        hrp.CFrame = CFrame.new(lastHoldPos)
                        hrp.AssemblyLinearVelocity = Vector3.zero
                    end

                elseif engaged then
                    release()
                    setStatus("✅ Pirate Raid kết thúc - chờ đợt tiếp theo")

                elseif _G.PirateRaidAutoTravel and tick() < armedUntil then
                    -- Chưa có hải tặc nhưng đã nghe thông báo -> bay sẵn tới lâu đài
                    local dest = center + Vector3.new(0, 60, 0)
                    if (hrp.Position - dest).Magnitude > 150 then
                        _G.PirateRaidBusy = true
                        setStatus("✈️ Pirate Raid sắp bắt đầu - đang bay tới Castle on the Sea...")
                        _G.FlyStraight(function() return dest end, tonumber(_G.PirateRaidSpeed) or 300, function()
                            return wanted() and tick() < armedUntil and #pirates(center) == 0
                        end, 40)
                        _G.PirateRaidBusy = false
                    else
                        setStatus("⏳ Đã tới lâu đài, chờ hải tặc xuất hiện...")
                        hrp.CFrame = CFrame.new(dest)
                        hrp.AssemblyLinearVelocity = Vector3.zero
                    end

                else
                    setStatus("😴 Chưa có Pirate Raid (cứ 75 phút 1 lần) - đang chờ")
                end
            end)
            if not ok then
                if _G.PirateRaidDebug then warn("[PirateRaid] lỗi:", err) end
                release()
                task.wait(1)
            end
        end
    end
    end) -- task.spawn: vòng lặp chạy nền, không chặn phần còn lại của script
end)()

-- Nút bật/tắt + thẻ trạng thái trên tab Farm
;(function()
    createToggleFeature(farmPage, "AutoPirateRaidToggle", "Auto Pirate Raid",
        "Pirates attack Castle on the Sea (every 75 minutes): travel there automatically, defeat them all, then wait for the final enemy. With Auto Farm enabled, handle the Pirate Raid first and resume farming afterward",
        33, _G.PirateRaidFarm, function(state)
            _G.PirateRaidFarm = state
            if not state then _G.PirateRaidBusy = false end
        end)

    local card = Instance.new("Frame")
    card.Size = UDim2.new(1, 0, 0, 34)
    card.BackgroundColor3 = BANANA_CARD
    card.LayoutOrder = 34
    card.Parent = farmPage
    addCorner(card, 8)
    addStroke(card, BANANA_CARD_BORDER, 1)

    local txt = Instance.new("TextLabel")
    txt.Size = UDim2.new(1, -24, 1, 0)
    txt.Position = UDim2.new(0, 12, 0, 0)
    txt.BackgroundTransparency = 1
    txt.TextColor3 = Color3.fromRGB(190, 190, 200)
    txt.TextSize = 11
    txt.Font = Enum.Font.Gotham
    txt.TextWrapped = true
    txt.TextXAlignment = Enum.TextXAlignment.Left
    txt.Parent = card

    _G.MHSpawn(function()
        while txt.Parent do
            txt.Text = "🏴‍☠️ Pirate Raid: " .. tostring(_G.PirateRaidStatus or "-")
            task.wait(0.5)
        end
    end)
end)()

-- VÒNG LẶP CHUYỂN & BAY QUA NHIỀU ĐIỂM FARM MATERIAL KHÁC NHAU (Sea 1 / 2 / 3)
_G.MHSpawn(function()
    while true do
        task.wait(0.05)
        if autoFarmMaterialEnabled then
            pcall(function()
                if not Q.SmartController.canRun("material") then return end -- nhường theo bộ điều phối ưu tiên chung
                -- Chưa hồi sinh xong / đang chết thì chờ, không điều khiển nhân vật cũ
                do
                    local c0 = LocalPlayer.Character
                    local h0 = c0 and c0:FindFirstChildOfClass("Humanoid")
                    if not h0 or h0.Health <= 0 or not c0:FindFirstChild("HumanoidRootPart")
                        or tick() - (Q.lastCharSpawn or 0) < 1.5 then return end
                end
                -- Không farm được (chưa chọn / material không có ở Sea này) -> chỉ thông báo, không bay lung tung
                if not MatFarm.getMobSet() then return end

                equipSelectedWeapon()
                local character = LocalPlayer.Character
                if character and character:FindFirstChild("HumanoidRootPart") then
                    local hrp = character.HumanoidRootPart
                    local heightOffset = FA.hoverH()
                    local enemy = MatFarm.getEnemy()

                    if enemy and enemy:FindFirstChild("HumanoidRootPart") then
                        local enemyHrp = enemy.HumanoidRootPart
                        if _G.MHBringMobsAt then
                            pcall(_G.MHBringMobsAt, enemyHrp.Position, function(otherMob)
                                return otherMob ~= enemy
                            end)
                        end

                        local targetPos = FA.getFarmPosition(enemyHrp, heightOffset)
                        local _, yaw, _ = enemyHrp.CFrame:ToOrientation()
                        local targetCFrame = CFrame.new(targetPos) * CFrame.fromOrientation(0, yaw, 0)
                        local distance = (hrp.Position - targetPos).Magnitude

                        -- Quái ở Underwater City mà đang đứng ngoài -> vào thành phố trước
                        if MatFarm.enterIfNeeded(hrp, enemyHrp.Position) then return end

                        if distance > 100 then
                            if not currentFlyTween or targetEnemy ~= enemy then
                                targetEnemy = enemy
                                if currentFlyTween then currentFlyTween:Cancel() end
                                currentFlyTween = TweenService:Create(hrp, TweenInfo.new(distance / flySpeed, Enum.EasingStyle.Linear), {CFrame = targetCFrame})
                                currentFlyTween:Play()
                                do local tw = currentFlyTween; tw.Completed:Connect(function() if currentFlyTween == tw then currentFlyTween = nil end end) end
                            end
                        else
                            if currentFlyTween then currentFlyTween:Cancel(); currentFlyTween = nil end
                            targetEnemy = enemy
                            FA.hoverSet(hrp, targetPos)
                        end
                    else
                        -- Chưa có quái: bay tới các điểm hồi sinh của quái rớt material ở Sea hiện tại
                        local matPosList = MatFarm.getPoints()
                        if #matPosList > 0 then
                            if currentMatPointIndex > #matPosList then
                                currentMatPointIndex = 1
                            end

                            local currentTargetPoint = matPosList[currentMatPointIndex]

                            if MatFarm.enterIfNeeded(hrp, currentTargetPoint) then return end

                            local standPos = FA.getFarmPosition(currentTargetPoint, heightOffset)
                            local distToMat = (hrp.Position - standPos).Magnitude

                            if distToMat > 15 then
                                if not currentFlyTween or targetEnemy ~= (selectedMaterialTarget .. "_" .. currentMatPointIndex) then
                                    targetEnemy = selectedMaterialTarget .. "_" .. currentMatPointIndex
                                    if currentFlyTween then currentFlyTween:Cancel() end
                                    currentFlyTween = TweenService:Create(hrp, TweenInfo.new(distToMat / flySpeed, Enum.EasingStyle.Linear), {CFrame = CFrame.new(standPos)})
                                    currentFlyTween:Play()
                                    do local tw = currentFlyTween; tw.Completed:Connect(function() if currentFlyTween == tw then currentFlyTween = nil end end) end
                                end
                            else
                                if currentFlyTween then currentFlyTween:Cancel(); currentFlyTween = nil end
                                FA.hoverSet(hrp, standPos)

                                if tick() - lastPointSwitchTime > 2.5 then
                                    lastPointSwitchTime = tick()
                                    currentMatPointIndex = (currentMatPointIndex % #matPosList) + 1
                                end
                            end
                        end
                    end
                end
            end)
        end
    end
end)
-- ================== SỬA LỖI: BAY TỚI RỒI NHÂN VẬT BỊ RESET, FARM KHÔNG CHẠY LẠI ==================
-- Nguyên nhân phần "farm không chạy": khi nhân vật chết, tween bay (currentFlyTween) và mục tiêu cũ (targetEnemy)
-- vẫn còn trỏ vào nhân vật cũ. Vòng farm thấy "đang có tween / đã đúng mục tiêu" nên KHÔNG tạo tween mới cho
-- nhân vật mới -> đứng yên. Giờ mỗi lần hồi sinh sẽ xoá sạch trạng thái bay & mục tiêu để farm tự chạy lại.
function FA.resetFlightState()
    if currentFlyTween then pcall(function() currentFlyTween:Cancel() end); currentFlyTween = nil end
    if currentMoveTween then pcall(function() currentMoveTween:Cancel() end); currentMoveTween = nil end
    targetEnemy = nil
    EH.hoverBoss = nil; EH.goalPos = nil; EH.holdPos = nil; EH.flyBoss = nil; EH.wasLive = false
    -- Xoá mọi cờ "đang bận" / đang bay còn sót từ nhân vật cũ (nếu không các chức năng sẽ đứng yên sau khi reset)
    submergedTravelBusy = false
    submergedTravelLast = 0
    Q.flyingToGate = false; Q.flyingToExit = false
    Q.gateArriveAt = nil; Q.exitNearAt = nil
    Q.skyEntranceWaitUntil = 0; Q.entranceWaitUntil = 0
    Q.NC = nil
    _G.__FlyN = 0
    _G.FruitPickupBusy = false; _G.PirateRaidBusy = false; _G.EliteBusy = false
    if MatFarm then MatFarm.locked = nil end
    TY.hover = nil; TY.goal = nil; TY.hold = nil; TY.curMob = nil
end

function FA.watchDeath(char)
    local hum = char:WaitForChild("Humanoid", 10)
    if not hum then return end
    hum.Died:Connect(function()
        local hrp = char:FindFirstChild("HumanoidRootPart")
        local pos = hrp and hrp.Position
        FA.resetFlightState()

        -- Chỉ quay lại cổng sau khi chết nếu trước đó đã xác nhận portal/boss.
        -- Nếu chết khi đang farm quái Cake Land thì không tự giả lập trạng thái đã mở cổng.
        if autoFarmEnabled and selectedFarmTarget == "Cake Prince" and World3 and not (Q.DK and Q.DK.on) then
            local hadOpenPortalRun = Q.cakePortalOpen or Q.cakePortalTransitioned or Q.cakeBossSeen or cakePortalEntryAt > 0
            Q.cakePortalTransitioned = false
            Q.cakePortalWaitPos = nil
            Q.cakePortalTransitionedAt = 0
            Q.cakeBossSeenInBossArea = false
            cakePortalEntryAt = 0
            Q.cakeTry = 0
            Q.cakeLastTouch = 0
            Q.cakeGateSince = nil
            Q._cakeBossCache = nil
            if hadOpenPortalRun then
                Q.cakePortalOpen = true
                Q.cakeReturnAfterDeath = true
                isCakePrinceReady = true
                Q.cakeBossSeen = true
                Q.cakeBossSeenAt = tick()
                Q.cakeNeedSummon = false
                Q.cakeLatchUntil = tick() + 180
                cakeStatusText.Text = "💀 Đã chết trong khu boss — hồi sinh xong sẽ quay lại cổng Cake Prince..."
                print("[CakePrince] Người chơi chết trong lượt boss/portal đã xác nhận; sẽ quay lại cổng")
            else
                Q.cakePortalOpen = false
                Q.cakeReturnAfterDeath = false
                Q.cakeBossSeen = false
                isCakePrinceReady = false
                cakeStatusText.Text = "💀 Đã chết khi farm Cake Land — hồi sinh xong tiếp tục farm và kiểm tra cổng."
                print("[CakePrince] Người chơi chết trước khi cổng mở; sẽ tiếp tục farm Cake Land")
            end
        end

        _G.LastDeathInfo = string.format("Chết tại (%.0f, %.0f, %.0f) | farm=%s elite=%s",
            pos and pos.X or 0, pos and pos.Y or 0, pos and pos.Z or 0,
            tostring(autoFarmEnabled), tostring(_G.EliteHunter))
        print("[AutoFarm]", _G.LastDeathInfo)
    end)
end

LocalPlayer.CharacterAdded:Connect(function(char)
    FA.resetFlightState()
    _G.MHSpawn(FA.watchDeath, char)
    -- chờ nhân vật tải xong rồi mới cho vòng farm chạy tiếp (tránh bay khi chưa có HumanoidRootPart)
    char:WaitForChild("HumanoidRootPart", 10)
    task.wait(0.5)
    FA.resetFlightState()
end)
if LocalPlayer.Character then _G.MHSpawn(FA.watchDeath, LocalPlayer.Character) end

-- Chống rơi xuyên map khi đang farm: noclip làm nhân vật mất va chạm nên trọng lực kéo xuống -> rơi khỏi map
-- -> chết ("reset"). Giữ lực đẩy lên (chỉ trục Y) triệt tiêu trọng lực trong lúc bay / treo trên đầu quái.
RunService.Stepped:Connect(function()
    local char = LocalPlayer.Character
    local hrp = char and char:FindFirstChild("HumanoidRootPart")
    if not hrp then return end
    local farming = FA.isFarming() or autoChestEnabled or _G.FruitPickupBusy or (_G.__FlyN or 0) > 0 or _G.BuyMeleeActive == true
    local bv = hrp:FindFirstChild("FarmAntiFall")
    if farming then
        if not bv then
            bv = Instance.new("BodyVelocity")
            bv.Name = "FarmAntiFall"
            bv.MaxForce = Vector3.new(0, 1e6, 0)   -- chỉ giữ trục Y, không cản bay ngang
            bv.Velocity = Vector3.zero
            bv.Parent = hrp
        end

        -- GIỮ NHÂN VẬT ĐỨNG THẲNG: khi cầm Trái Ác Quỷ (đòn trái, knockback, noclip + rơi tự do) nhân vật hay bị
        -- ngã / ragdoll / PlatformStand nên nằm ngang. Mỗi frame: tắt các trạng thái ngã và dựng thẳng lại thân.
        local hum = char:FindFirstChildOfClass("Humanoid")
        if hum and hum.Health > 0 then
            if FA._stateChar ~= char then
                FA._stateChar = char
                pcall(function()
                    hum:SetStateEnabled(Enum.HumanoidStateType.FallingDown, false)
                    hum:SetStateEnabled(Enum.HumanoidStateType.Ragdoll, false)
                    hum:SetStateEnabled(Enum.HumanoidStateType.Seated, false)
                end)
            end
            if hum.PlatformStand then hum.PlatformStand = false end
            if hum.Sit then hum.Sit = false end
            local st = hum:GetState()
            if st == Enum.HumanoidStateType.FallingDown or st == Enum.HumanoidStateType.Ragdoll
                or st == Enum.HumanoidStateType.Physics then
                pcall(function() hum:ChangeState(Enum.HumanoidStateType.GettingUp) end)
            end

            local cf = hrp.CFrame
            if cf.UpVector.Y < 0.98 then
                local look = cf.LookVector
                local flat = Vector3.new(look.X, 0, look.Z)
                if flat.Magnitude < 0.1 then
                    -- đang nằm úp/ngửa: lấy hướng từ vector bên phải
                    local r = cf.RightVector
                    flat = Vector3.new(-r.Z, 0, r.X)
                end
                if flat.Magnitude > 1e-3 then
                    hrp.CFrame = CFrame.lookAt(cf.Position, cf.Position + flat.Unit)
                    hrp.AssemblyAngularVelocity = Vector3.zero
                end
            end
        end
    elseif bv then
        bv:Destroy()
    end
end)

-- Gọi tay: _G.GoSubmerged() -> tự bay tới Submarine Worker và xuống đảo dưới nước (Sea 3)
_G.GoSubmerged = function()
    if not World3 then
        warn("[GoSubmerged] Only available in Sea 3")
        return
    end
    if getLevel() < 2600 then
        warn("[GoSubmerged] Cần Level 2600 trở lên để đi xuống Submerged Island")
        if Q.SUB and Q.SUB.set then Q.SUB.set("Cần Level 2600 trở lên") end
        return
    end
    if Q.SUB and Q.SUB.force then
        print("[GoSubmerged] Running rồi")
        return
    end
    _G.MHSpawn(function()
        Q.SUB.force = true   -- cho phép bay + noclip kể cả khi Auto Farm đang tắt
        Q.SUB.set("Starting travel to the submerged island (GoSubmerged)")
        local done = false
        for _ = 1, 30 do
            local char = LocalPlayer.Character
            local hrp = char and char:FindFirstChild("HumanoidRootPart")
            if not hrp then
                LocalPlayer.CharacterAdded:Wait()
                task.wait(1)
            else
                local okC, stillNeed = pcall(Q.enterIfNeeded, hrp, SUBMERGED_ENTRY_POS)
                if okC and not stillNeed then
                    done = true
                    break
                end
                if not okC then warn("[GoSubmerged] lỗi:", stillNeed) end
                task.wait(1)
            end
        end
        Q.SUB.force = false
        if done then
            Q.SUB.set("Đã xuống đảo dưới nước")
            print("[GoSubmerged] Đã ở Submerged Island")
        else
            warn("[GoSubmerged] Chưa xác nhận được dịch chuyển sau nhiều lần thử. Đứng gần Submarine Worker, kiểm tra hội thoại/Yes rồi chạy _G.DumpSubmarine() để xem log.")
        end
    end)
end

-- Chẩn đoán: in thông tin NPC Submarine Worker, prompt, nút hội thoại
_G.DumpSubmarine = function()
    local w = Q.submergedFindWorker()
    local root = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
    print("[DumpSubmarine] Sea3 =", World3, "| Level =", getLevel(), "| trong đảo =", Q.submergedInside())
    if not w then
        print("[DumpSubmarine] KHÔNG thấy NPC 'Submarine Worker' trong workspace (chưa tải? đứng quá xa?)")
    else
        local pos
        pcall(function() pos = w:IsA("BasePart") and w.Position or w:GetPivot().Position end)
        print("[DumpSubmarine] NPC:", w:GetFullName(), "| pos =", tostring(pos),
              "| khoảng cách =", (root and pos) and math.floor((root.Position - pos).Magnitude) or "?")
        for _, d in ipairs(w:GetDescendants()) do
            if d:IsA("ProximityPrompt") then
                print("   ProximityPrompt:", d:GetFullName(), "| Enabled =", d.Enabled, "| Action =", d.ActionText,
                      "| Key =", tostring(d.KeyboardKeyCode), "| Dist =", d.MaxActivationDistance)
            elseif d:IsA("ClickDetector") then
                print("   ClickDetector:", d:GetFullName())
            end
        end
    end
    print("[DumpSubmarine] fireproximityprompt =", typeof(fireproximityprompt), "| firesignal =", typeof(firesignal),
          "| VirtualInputManager =", tostring(okVIM))
    for _, word in ipairs({"yes", "no", "nevermind"}) do
        local btn = Q.submergedFindButton(word)
        print("   nút '" .. word .. "':", btn and btn:GetFullName() or "không thấy")
    end
    print("   câu thoại hiện tại:", Q.submergedDialogText())
end

-- VÒNG LẶP AUTO FARM CHÍNH
_G.MHSpawn(function()
    while true do
        task.wait(0.05)
        if autoFarmEnabled then
            pcall(function()
                if not Q.SmartController.canRun("farm") then return end -- nhường theo bộ điều phối ưu tiên chung
                -- Chưa hồi sinh xong / đang chết thì chờ, không điều khiển nhân vật cũ
                do
                    local c0 = LocalPlayer.Character
                    local h0 = c0 and c0:FindFirstChildOfClass("Humanoid")
                    if not h0 or h0.Health <= 0 or not c0:FindFirstChild("HumanoidRootPart")
                        or tick() - (Q.lastCharSpawn or 0) < 1.5 then return end
                end
                -- Không khóa Auto Farm ở level 2800; nếu level cao hơn, GetQuestData() dùng quest cuối đã khai báo.

                if selectedFarmTarget == "Bones" and not World3 then
                    Q.BonesFarm.setStatus("Chỉ hoạt động ở Sea 3")
                    cancelFarmTween()
                    targetEnemy = nil
                    return
                elseif selectedFarmTarget ~= "Bones" then
                    Q.BonesFarm.setStatus("Disabled")
                end

                equipSelectedWeapon()
                local character = LocalPlayer.Character
                if character and character:FindFirstChild("HumanoidRootPart") then
                    local hrp = character.HumanoidRootPart

                    -- Nếu game đã dịch chuyển nhân vật khỏi cổng sau khi chạm, chốt trạng thái
                    -- đã vào khu boss. Không được bay ngược về cổng trong lúc chờ boss tải.
                    if selectedFarmTarget == "Cake Prince" and cakePortalEntryAt > 0 then
                        local gateDistance = (hrp.Position - CAKE_PRINCE_GATE_POS).Magnitude
                        if not Q.cakePortalTransitioned and tick() - cakePortalEntryAt <= 60 and gateDistance > 180 then
                            Q.cakePortalTransitioned = true
                            Q.cakePortalOpen = true
                            isCakePrinceReady = true
                            Q.cakeNeedSummon = false
                            Q.cakePortalTransitionedAt = tick()
                            Q.cakePortalWaitPos = hrp.Position
                            Q.cakeLatchUntil = math.max(Q.cakeLatchUntil or 0, tick() + 60)
                            if Q.cakeReturnAfterDeath then
                                -- Đã vào lại khu boss sau hồi sinh; đợi boss stream vào rồi tiếp tục đánh.
                                Q.cakeReturnAfterDeath = false
                                Q.cakeBossSeen = true
                                Q.cakeBossSeenAt = tick()
                                Q.cakeBossSeenInBossArea = false
                                Q.cakeLatchUntil = math.max(Q.cakeLatchUntil or 0, tick() + 150)
                                cakeStatusText.Text = "✅ Đã quay lại khu Cake Prince — đang tìm boss để đánh tiếp..."
                            end
                            print("[CakePrince] Phát hiện đã qua cổng; chờ/tìm boss tại khu vực mới")
                        end
                        if Q.cakePortalTransitioned then
                            Q.cakePortalOpen = true
                            isCakePrinceReady = true
                            -- Nếu khu boss không tải sau thời gian dài, cho phép thử cổng lại thay vì kẹt vô hạn.
                            if not Q.cakeBossSeenInBossArea and tick() - (Q.cakePortalTransitionedAt or 0) > 45 then
                                Q.cakePortalTransitioned = false
                                Q.cakePortalWaitPos = nil
                                Q.cakePortalTransitionedAt = 0
                                Q.cakeBossSeen = false
                                Q.cakeBossSeenAt = 0
                                cakePortalEntryAt = 0
                                Q.cakeTry = 0
                                print("[CakePrince] Chưa tải thấy boss sau 45 giây; thử tiếp cổng Cake Prince")
                            end
                        end
                    end

                    -- QUAN TRỌNG: phải vào Submerged Island TRƯỚC KHI gọi ClaimQuest().
                    -- Nếu nhận quest trước ở Tiki Outpost, quest Submerged không thể nhận được,
                    -- ClaimQuest() trả false và vòng farm return liên tục nên không bao giờ tới bước di chuyển.
                    if selectedFarmTarget == "Auto Level" and World3 and getLevel() >= 2600 then
                        if Q.enterIfNeeded(hrp, SUBMERGED_ENTRY_POS) then
                            return -- đang đi tới NPC / chờ dịch chuyển / thử lại
                        end
                    end

                    if selectedFarmTarget == "Auto Level" then
                        if autoQuestEnabled and not ClaimQuest() then
                            return -- đang nhận quest, đợi xong mới đi farm
                        end
                    elseif selectedFarmTarget == "Cake Prince" and isCakePrinceReady then
                        -- Trạng thái boss/cổng được cập nhật bởi bộ kiểm tra 4 giây; không spam remote ở vòng 0,05 giây.
                    elseif selectedFarmTarget == "Cake Prince" and not isCakePrinceReady then
                        -- Nhận quest để lấy thêm EXP, nhưng nếu GUI quest lỗi thì vẫn tiếp tục hạ quái Cake Land
                        -- vì tiến độ gọi Cake Prince phụ thuộc số quái bị hạ, không nên đứng chờ GUI.
                        if autoQuestEnabled and World3 then Q.ClaimCakeQuest() end
                    elseif selectedFarmTarget == "Bones" then
                        -- Bones rơi từ quái Haunted Castle; không để lỗi nhận quest chặn việc farm vật phẩm.
                        if autoQuestEnabled and World3 then ClaimBonesQuest() end
                    end

                    local enemy
                    if selectedFarmTarget == "Auto Level" and Q.pickLevelTarget then
                        local okPick, pick = pcall(Q.pickLevelTarget, hrp and hrp.Position)
                        if okPick then enemy = pick else enemy = getTargetEnemy() end
                    else
                        enemy = getTargetEnemy()
                    end
                    -- Bắt boss ngay trong vòng farm chính (không đợi lần kiểm tra remote 4 giây).
                    if selectedFarmTarget == "Cake Prince" then
                        local liveCakeBoss = Q.FindLiveCakeBoss()
                        if liveCakeBoss then
                            Q.cakePortalOpen = true
                            isCakePrinceReady = true
                            Q.cakeNeedSummon = false
                            EH.cakeLeft = 0
                            Q.cakeBossSeen, Q.cakeBossSeenAt = true, tick()
                            Q.cakeLatchUntil = tick() + 150
                            do
                                local bh = liveCakeBoss:FindFirstChildOfClass("Humanoid")
                                Q.cakeHookedBoss = Q.cakeHookedBoss or setmetatable({}, {__mode = "k"})
                                if bh and not Q.cakeHookedBoss[liveCakeBoss] then
                                    Q.cakeHookedBoss[liveCakeBoss] = true
                                    bh.Died:Connect(function() Q.cakeBossDone("boss died") end)
                                end
                            end
                            -- Đang đánh boss: cấm gửi lệnh mở cổng/triệu hồi lại (làm boss reset) và nhớ vị trí boss.
                            Q.cakeSummonBlockUntil = tick() + 120
                            Q.cakeNeedSummon = false
                            do
                                local lbRoot = liveCakeBoss:FindFirstChild("HumanoidRootPart")
                                if lbRoot then Q.cakeLastBossPos = lbRoot.Position end
                            end

                            -- Sau khi cổng được kích hoạt đủ 2 giây, chọn boss làm mục tiêu chính.
                            -- Danh sách Fast Attack bên dưới cũng quét Model lồng bên trong Enemies để không bỏ sót boss.
                            -- Quy trình vẫn là: farm quái đảo bánh -> boss xuất hiện -> vào cổng -> áp sát và đánh boss.
                            local passedGate = Q.cakePortalTransitioned == true
                            if passedGate then
                                enemy = liveCakeBoss
                                if Q.cakePortalTransitioned then Q.cakeBossSeenInBossArea = true end
                                cakeStatusText.Text = string.find(string.lower(liveCakeBoss.Name), "dough king", 1, true)
                                    and "👑 Đã vào khu vực boss — đang farm Dough King!"
                                    or "👑 Đã vào khu vực boss — đang farm Cake Prince!"
                            else
                                enemy = nil
                                cakeStatusText.Text = "🚪 Cake Prince đã xuất hiện — đang bay tới cổng..."
                            end
                        elseif Q.cakeBossSeen and tick() - (Q.cakeBossSeenAt or 0) > 25
                            and not Q.cakeReturnAfterDeath
                            and (not Q.cakePortalTransitioned or Q.cakeBossSeenInBossArea) then
                            -- Chỉ xem là boss đã chết khi đã xác nhận boss ở khu đích;
                            -- model có thể tạm biến mất lúc portal đang chuyển dimension.
                            Q.cakeBossSeen = false
                            Q.cakeLatchUntil = 0
                            Q.cakeNeedSummon = false
                            Q.cakePortalOpen = false
                            isCakePrinceReady = false
                            EH.cakeLeft = nil
                            cakePortalEntryAt = 0
                            Q.cakeTry = 0
                            Q.cakePortalTransitioned = false
                            Q.cakePortalWaitPos = nil
                            Q.cakePortalTransitionedAt = 0
                            Q.cakeBossSeenInBossArea = false
                            Q._cakeBossCache = nil
                            Q.cakeLastBossPos = nil
                            -- Boss thật sự đã chết: chặn gửi lệnh mở cổng ngay lập tức (đợi đủ điều kiện mới).
                            Q.cakeSummonBlockUntil = tick() + 20
                        elseif not isCakePrinceReady and cakePortalEntryAt > 0 and not Q.cakePortalTransitioned then
                            cakePortalEntryAt = 0   -- cổng đóng: lần sau vào cổng lại từ đầu
                            Q.cakeTry = 0
                        end
                    end
                    if selectedFarmTarget == "Bones" then
                        if enemy then
                            Q.BonesFarm.setStatus("Đang đánh: " .. tostring(enemy.Name))
                        else
                            Q.BonesFarm.setStatus("Đang tìm quái / đến điểm hồi sinh")
                        end
                    end

                    -- Từ level 1350, Auto Level đã rời khu ShipQuest. Bỏ qua NPC Thuyền Ma
                    -- còn lưu/stream trên client để chúng không kéo nhân vật quay lại qua cổng.
                    if selectedFarmTarget == "Auto Level" and World2 and getLevel() >= 1350
                        and enemy and enemy:FindFirstChild("HumanoidRootPart")
                        and Q.isCursedShipPosition(enemy.HumanoidRootPart.Position) then
                        enemy = nil
                    end

                    local heightOffset = FA.hoverH()
                    if enemy and enemy:FindFirstChild("HumanoidRootPart") and Q.enterIfNeeded(hrp, enemy.HumanoidRootPart.Position, "main-farm", enemy.Name) then return end
                    
                    if enemy and enemy:FindFirstChild("HumanoidRootPart") then
                        local enemyHrp = enemy.HumanoidRootPart
                        if _G.MHBringMobsAt then
                            pcall(_G.MHBringMobsAt, enemyHrp.Position, function(otherMob)
                                return otherMob ~= enemy
                            end)
                        end

                        local targetPos = FA.getFarmPosition(enemyHrp, heightOffset)
                        local _, yaw, _ = enemyHrp.CFrame:ToOrientation()
                        local targetCFrame = CFrame.new(targetPos) * CFrame.fromOrientation(0, yaw, 0)
                        local distance = (hrp.Position - targetPos).Magnitude
                        
                        if distance > 100 then
                            if not currentFlyTween or targetEnemy ~= enemy then
                                targetEnemy = enemy
                                if currentFlyTween then currentFlyTween:Cancel() end
                                currentFlyTween = TweenService:Create(hrp, TweenInfo.new(distance / flySpeed, Enum.EasingStyle.Linear), {CFrame = targetCFrame})
                                currentFlyTween:Play()
                                do local tw = currentFlyTween; tw.Completed:Connect(function() if currentFlyTween == tw then currentFlyTween = nil end end) end
                            end
                        else
                            if currentFlyTween then currentFlyTween:Cancel(); currentFlyTween = nil end
                            targetEnemy = enemy
                            FA.hoverSet(hrp, targetPos)
                        end
                    else
                        -- Đã qua cổng nhưng boss chưa stream vào client: giữ vị trí hiện tại,
                        -- không lặp lại đường bay về cổng Cake Land.
                        if selectedFarmTarget == "Cake Prince" and Q.cakeBossSeen and Q.cakeLastBossPos
                            and tick() - (Q.cakeBossSeenAt or 0) <= 25 and not Q.cakeReturnAfterDeath
                            and (hrp.Position - Q.cakeLastBossPos).Magnitude <= 300 then
                            -- Boss tạm thời mất khỏi client (stream/đổi phase): đứng giữ vị trí cũ của boss,
                            -- KHÔNG quay về cổng/Cake Land để tránh làm hỏng lượt đánh boss.
                            targetEnemy = nil
                            if currentFlyTween then currentFlyTween:Cancel(); currentFlyTween = nil end
                            FA.hoverSet(hrp, FA.getFarmPosition(Q.cakeLastBossPos, heightOffset))
                            cakeStatusText.Text = "👑 Boss tạm thời mất — đang giữ vị trí chờ boss tải lại..."
                        elseif selectedFarmTarget == "Cake Prince" and Q.cakePortalTransitioned and cakePortalEntryAt > 0 then
                            targetEnemy = nil
                            if currentFlyTween then currentFlyTween:Cancel(); currentFlyTween = nil end
                            local holdPos = Q.cakePortalWaitPos or hrp.Position
                            FA.hoverSet(hrp, FA.getFarmPosition(holdPos, heightOffset))
                            cakeStatusText.Text = "🚪 Đã qua cổng — đang chờ tải/tìm boss Cake Prince..."
                        else
                        local destinationPos = nil
                        if selectedFarmTarget == "Auto Level" then
                            local qName, qLevel, qMob, qNpcPos, qMobPos = GetQuestData()
                            destinationPos = Q.pickCamp(qMob, qMobPos) or GetQuestMobSpawn(qMob, qMobPos) or qMobPos or qNpcPos
                        elseif selectedFarmTarget == "Cake Prince" then
                            if isCakePrinceReady then
                                -- Cổng mở: bay tới cổng; tới nơi sẽ liên tục thử chui vào (Q.cakeEnterGate) tới khi boss xuất hiện.
                                destinationPos = CAKE_PRINCE_GATE_POS
                            elseif autoQuestEnabled and World3 then
                                local _, _, cMobName, _, cMobPos = Q.GetCakeQuestData()
                                destinationPos = GetQuestMobSpawn(cMobName, cMobPos) or cMobPos or CAKE_ISLAND_POS
                            else
                                destinationPos = CAKE_ISLAND_POS
                            end
                        elseif selectedFarmTarget == "Bones" then
                            local _, _, bMobName, _, bMobPos = GetHauntedQuestData()
                            destinationPos = GetQuestMobSpawn(bMobName, bMobPos) or bMobPos or HAUNTED_CASTLE_POS
                        elseif selectedFarmTarget == "Farm Boss" and selectedBossTarget ~= "None" then
                            destinationPos = GetQuestMobSpawn(selectedBossTarget, bossSpawnLocations[selectedBossTarget]) or bossSpawnLocations[selectedBossTarget]
                        end

                        -- Chuyển cổng Thuyền Ma do Q.enterIfNeeded xử lý tập trung.
                        -- Không bay tới waypoint có tọa độ nằm bên trong thân tàu sau khi đã thoát.
                        if destinationPos and Q.enterIfNeeded(hrp, destinationPos, "main-farm",
                            selectedFarmTarget == "Farm Boss" and selectedBossTarget or nil) then return end
                        if destinationPos then
                            local cakeGateEntry = selectedFarmTarget == "Cake Prince"
                                and isCakePrinceReady and (destinationPos - CAKE_PRINCE_GATE_POS).Magnitude < 1
                            -- Yêu cầu tải map quanh cổng (StreamingEnabled) để cổng/boss kịp xuất hiện khi bay tới.
                            if cakeGateEntry and tick() - (Q.cakeStreamAt or 0) > 5 then
                                Q.cakeStreamAt = tick()
                                _G.MHSpawn(function()
                                    pcall(function() LocalPlayer:RequestStreamAroundAsync(CAKE_PRINCE_GATE_POS) end)
                                end)
                            end
                            -- Khi cổng mở, bay tới đúng mặt cổng thay vì lơ lửng cao hơn nó.
                            local islandTargetPos = cakeGateEntry
                                and (CAKE_PRINCE_GATE_POS + Vector3.new(0, 1.5, 0))
                                or FA.getFarmPosition(destinationPos, heightOffset)
                            local distToIsland = (hrp.Position - islandTargetPos).Magnitude
                            
                            local approachThreshold = cakeGateEntry and 8 or 20
                            if distToIsland > approachThreshold then
                                if not currentFlyTween or targetEnemy ~= selectedFarmTarget then
                                    targetEnemy = selectedFarmTarget
                                    if currentFlyTween then currentFlyTween:Cancel() end
                                    
                                    currentFlyTween = TweenService:Create(hrp, TweenInfo.new(distToIsland / flySpeed, Enum.EasingStyle.Linear), {CFrame = CFrame.new(islandTargetPos)})
                                    currentFlyTween:Play()
                                    
                                    do local tw = currentFlyTween; tw.Completed:Connect(function() if currentFlyTween == tw then currentFlyTween = nil end end) end
                                end
                            else
                                if currentFlyTween then currentFlyTween:Cancel(); currentFlyTween = nil end
                                targetEnemy = selectedFarmTarget
                                if cakeGateEntry then
                                    Q.cakeEnterGate(hrp)
                                else
                                    FA.hoverSet(hrp, islandTargetPos)
                                end
                            end
                        else
                            targetEnemy = nil
                            if currentFlyTween then currentFlyTween:Cancel(); currentFlyTween = nil end
                        end
                        end -- not waiting inside Cake Prince dimension
                    end
                end
            end)
        else
            -- QUAN TRỌNG: lúc Shop đang bay mua võ, Auto Farm đã được tạm tắt.
            -- Không được để vòng lặp này hủy Tween bay tới cổng Underwater City mỗi 0.05 giây.
            -- Chỉ dọn Tween khi không có thao tác mua võ độc lập đang chạy.
            if not autoFarmMaterialEnabled
                and not _G.BuyMeleeActive
                and not _G.EliteHunter and not _G.EliteBusy
                and not _G.TyrantFarm and not _G.TyrantSummon
                and not _G.PirateRaidBusy
                and not _G.AutoUnlockSeaBusy and not _G.FruitPickupBusy
                and not (Q.DK and Q.DK.on) and not (Q.SB and Q.SB.on)
                and not (Q.MeleeShop and Q.MeleeShop.running)
                and not autoChestEnabled and not Q.flyingToExit
                and not (Q.SUB and Q.SUB.force)
                then
                -- flyTo (nhận quest, Chest...) dùng currentMoveTween, vòng này trước đây không hủy nó.
                if currentMoveTween then
                    pcall(function() currentMoveTween:Cancel() end)
                    currentMoveTween = nil
                end
                targetEnemy = nil
                if currentFlyTween then
                    pcall(function() currentFlyTween:Cancel() end)
                    currentFlyTween = nil
                end
            end
        end
    end
end) 


-- =========================================================
-- AUTO DOUGH KING (Sea 3)
--  Quy trình (theo Blox Fruits Wiki):
--   1) Sweet Chalice = 1 God's Chalice + 10 Conjured Cocoa, đổi ở NPC "Sweet Crafter" (Chocolate Land)
--   2) Đánh đủ 500 quái ở Cake Land (dùng chức năng Cake Prince có sẵn)
--   3) Người đang giữ Sweet Chalice nói chuyện với NPC "drip_mama" -> Dough King xuất hiện
--      (nếu KHÔNG có Sweet Chalice thì drip_mama sẽ gọi Cake Prince thay vì Dough King)
--   4) Đánh Dough King
--  Toàn bộ nằm trong bảng Q.DK để không tốn thêm biến local cấp cao nhất.
-- =========================================================
Q.DK = { on = false, running = false, status = "Disabled", sawBoss = false,
         once = true,          -- true: hạ Dough King xong thì tự tắt
         invAt = 0, inv = { sweet = false, gods = 0, cocoa = 0 },
         lastCraft = 0, lastSummon = 0 }

function Q.DK.setStatus(text)
    Q.DK.status = text
    if Q.DK.label then pcall(function() Q.DK.label.Text = "🍩 Dough King: " .. text end) end
end

function Q.DK.makeUI()
    local card = Instance.new("Frame")
    card.Size = UDim2.new(1, 0, 0, 40)
    card.BackgroundColor3 = BANANA_CARD
    card.LayoutOrder = 35
    card.Parent = farmPage
    addCorner(card, 8)
    addStroke(card, Color3.fromRGB(255, 170, 0), 1.2)
    local lbl = Instance.new("TextLabel")
    lbl.Size = UDim2.new(1, -24, 1, 0)
    lbl.Position = UDim2.new(0, 12, 0, 0)
    lbl.BackgroundTransparency = 1
    lbl.Text = "🍩 Dough King: Disabled"
    lbl.TextColor3 = Color3.fromRGB(255, 215, 0)
    lbl.TextSize = 12
    lbl.Font = Enum.Font.GothamBold
    lbl.TextXAlignment = Enum.TextXAlignment.Left
    lbl.TextWrapped = true
    lbl.Parent = card
    Q.DK.label = lbl
end

-- Quét kho đồ: Sweet Chalice / God's Chalice / Conjured Cocoa
function Q.DK.refreshInv(force)
    if not force and tick() - Q.DK.invAt < 4 then return Q.DK.inv end
    Q.DK.invAt = tick()
    local res = { sweet = false, gods = 0, cocoa = 0 }
    local function scan(c)
        if not c then return end
        for _, t in ipairs(c:GetChildren()) do
            local n = string.lower(t.Name)
            if string.find(n, "sweet chalice", 1, true) then res.sweet = true end
        end
    end
    scan(LocalPlayer:FindFirstChild("Backpack")); scan(LocalPlayer.Character)
    local commF = getCommF()
    local gotInv = false
    if commF then
        -- Thử tối đa 3 lần: server đôi khi trả nil/rỗng ngay sau khi vừa nhặt/đổi đồ.
        for attempt = 1, 3 do
            local ok, inv = pcall(function() return commF:InvokeServer("getInventory") end)
            if ok and type(inv) == "table" then
                local found = 0
                -- Duyệt đệ quy: chấp nhận cả dạng mảng phẳng lẫn dạng lồng (Materials/Items...),
                -- tên so khớp không phân biệt hoa thường, số lượng đọc từ nhiều tên trường.
                local function walk(t, depth)
                    if depth > 4 then return end
                    for k, it in pairs(t) do
                        if type(it) == "table" then
                            local hasCount = it.Count or it.count or it.Amount or it.Quantity
                            -- Dạng map: inv["Conjured Cocoa"] = {Count = 13} (không có trường Name) -> lấy tên từ key.
                            local nm = it.Name or it.name or it.ItemName or (hasCount and type(k) == "string" and k or nil)
                            if type(nm) == "string" then
                                found = found + 1
                                local n = string.lower((nm:gsub("^%s+", ""):gsub("%s+$", "")))
                                local c = tonumber(it.Count) or tonumber(it.count) or tonumber(it.Amount)
                                    or tonumber(it.Quantity) or tonumber(it.Value) or 1
                                if n == "sweet chalice" then res.sweet = true end
                                if n == "god's chalice" or n == "gods chalice" then res.gods = res.gods + c end
                                if n == "conjured cocoa" then res.cocoa = res.cocoa + c end
                            else
                                walk(it, depth + 1)
                            end
                        elseif type(k) == "string" and type(it) == "number" then
                            -- Dạng map: ["Conjured Cocoa"] = 13
                            local n = string.lower(k)
                            if n == "sweet chalice" and it > 0 then res.sweet = true end
                            if n == "god's chalice" or n == "gods chalice" then res.gods = res.gods + it end
                            if n == "conjured cocoa" then res.cocoa = res.cocoa + it end
                            found = found + 1
                        end
                    end
                end
                walk(inv, 0)
                if found > 0 then gotInv = true; break end
            end
            task.wait(0.3)
        end
    end

    -- Không đọc được kho đồ lần này -> giữ số liệu tốt gần nhất, KHÔNG ghi đè bằng 0
    -- (nguyên nhân hiển thị "Farm Conjured Cocoa 0/10" dù trong túi đã có 13).
    if not gotInv and Q.DK.inv and Q.DK.invGood then
        res.gods = math.max(res.gods, Q.DK.inv.gods or 0)
        res.cocoa = math.max(res.cocoa, Q.DK.inv.cocoa or 0)
        res.sweet = res.sweet or Q.DK.inv.sweet
        Q.DK.invAt = tick() - 3  -- thử đọc lại sớm hơn (sau ~1s)
    elseif gotInv then
        Q.DK.invGood = true
        if res.cocoa == 0 and not Q.DK._dbgPrinted then
            -- Chẩn đoán một lần: in vài tên vật phẩm nhận được để biết server trả dạng gì.
            Q.DK._dbgPrinted = true
            pcall(function()
                local names = {}
                local function dump(t, d)
                    if d > 3 or #names >= 12 then return end
                    for k, it in pairs(t) do
                        if type(it) == "table" then
                            local nm = it.Name or it.name or (type(k) == "string" and k or nil)
                            if nm then names[#names + 1] = tostring(nm) .. "x" .. tostring(it.Count or it.Amount or "?")
                            else dump(it, d + 1) end
                        end
                    end
                end
                dump(commF and commF:InvokeServer("getInventory") or {}, 0)
                print("[DoughKing] Không thấy Conjured Cocoa trong getInventory. Mẫu dữ liệu:", table.concat(names, ", "))
            end)
        end
    end
    Q.DK.inv = res
    return res
end

function Q.DK.findBoss()
    local enemies = workspace:FindFirstChild("Enemies")
    if not enemies then return nil end
    for _, m in ipairs(enemies:GetChildren()) do
        if string.find(string.lower(m.Name), "dough king", 1, true) then
            local hum = m:FindFirstChildOfClass("Humanoid")
            if hum and hum.Health > 0 then return m end
        end
    end
    return nil
end

function Q.DK.norm(n) return (string.lower(tostring(n)):gsub("[^%a]", "")) end

Q.DK._npcCache = {}
-- `fresh` = true: bỏ qua cache "không thấy" (dùng khi vừa bay tới nơi để NPC kịp tải).
function Q.DK.findNpc(frag, fresh)
    local cache = Q.DK._npcCache[frag]
    local now = tick()
    if cache then
        if cache.npc and cache.npc.Parent then return cache.npc end
        if not cache.npc and not fresh and now - cache.at < 1.5 then return nil end
    end
    local enemies = workspace:FindFirstChild("Enemies")
    local function ok(m)
        return m:IsA("Model")
            and string.find(Q.DK.norm(m.Name), frag, 1, true)
            and not Players:GetPlayerFromCharacter(m)
            and not (enemies and m:IsDescendantOf(enemies))
    end
    local found
    local npcs = workspace:FindFirstChild("NPCs")
    if npcs then
        for _, m in ipairs(npcs:GetChildren()) do if ok(m) then found = m break end end
    end
    if not found then
        for _, m in ipairs(workspace:GetDescendants()) do
            if ok(m) then found = m break end
        end
    end
    Q.DK._npcCache[frag] = {npc = found, at = now}
    return found
end

-- Tắt mọi chế độ farm khác + cập nhật ô tick trên menu
function Q.DK.stopFarms()
    for _, nm in ipairs({"AutoFarmTargetToggle", "AutoFarmMaterialToggle", "AutoFarmBossToggle", "AutoEliteHunterToggle"}) do
        if toggleUpdateFuncs[nm] then pcall(toggleUpdateFuncs[nm], false) end
    end
    autoFarmEnabled = false
    autoFarmMaterialEnabled = false
    _G.EliteHunter = false
    _G.EliteBusy = false
end

function Q.DK.farmCake()
    if autoFarmEnabled and selectedFarmTarget == "Cake Prince" and not autoFarmMaterialEnabled and not _G.EliteHunter then return end
    Q.DK.stopFarms()
    selectedFarmTarget = "Cake Prince"
    pcall(function() farmDropdownLabel.Text = "Target: Cake Prince" end)
    autoQuestEnabled = true
    autoFarmEnabled = true
    if toggleUpdateFuncs["AutoFarmTargetToggle"] then pcall(toggleUpdateFuncs["AutoFarmTargetToggle"], true) end
    if toggleUpdateFuncs["AutoQuestToggle"] then pcall(toggleUpdateFuncs["AutoQuestToggle"], true) end
end

function Q.DK.farmCocoa()
    if autoFarmMaterialEnabled and selectedMaterialTarget == "Conjured Cocoa" then return end
    Q.DK.stopFarms()
    selectedMaterialTarget = "Conjured Cocoa"
    pcall(function() materialDropdownLabel.Text = "📦 Material: Conjured Cocoa" end)
    currentMatPointIndex = 1
    autoFarmMaterialEnabled = true
    if toggleUpdateFuncs["AutoFarmMaterialToggle"] then pcall(toggleUpdateFuncs["AutoFarmMaterialToggle"], true) end
end

function Q.DK.farmElite()
    if _G.EliteHunter then return end
    Q.DK.stopFarms()
    _G.EliteHunter = true
    if toggleUpdateFuncs["AutoEliteHunterToggle"] then pcall(toggleUpdateFuncs["AutoEliteHunterToggle"], true) end
end

-- Bay tới NPC rồi nói chuyện, bấm các nút lựa chọn (Yes/Accept/Trade...) cho tới khi stopFn() = true
function Q.DK.talk(npc, words, stopFn, maxSec)
    local char = LocalPlayer.Character
    local root = char and char:FindFirstChild("HumanoidRootPart")
    if not root or not npc then return false end
    local pos
    pcall(function() pos = npc:IsA("BasePart") and npc.Position or npc:GetPivot().Position end)
    if not pos then return false end

    if (root.Position - pos).Magnitude > 12 then
        pcall(function()
            flyTo(CFrame.new(pos + Vector3.new(0, 3, 0)), math.max(flySpeed, 220), function()
                return Q.DK.on and LocalPlayer.Character ~= nil
            end)
        end)
    end

    Q.submergedOpenDialog(npc)
    local t0, lastClick, lastOpen, lastText, clicked = tick(), 0, tick(), "", false
    while Q.DK.on and tick() - t0 < (maxSec or 15) do
        task.wait(0.3)
        if stopFn() then return true end

        local txt = Q.submergedDialogText()
        if txt ~= "" and txt ~= lastText then
            lastText = txt
            Q.qlog("DoughKing: NPC nói -> " .. txt:sub(1, 90))
        end

        local btn
        for _, w in ipairs(words) do
            btn = Q.submergedFindButton(w)
            if btn then break end
        end
        if btn then
            if tick() - lastClick > 0.8 then
                lastClick = tick()
                clicked = true
                Q.qlog("DoughKing: bấm nút hội thoại")
                Q.submergedClickGui(btn)
            end
        elseif tick() - lastOpen > 2.5 and not clicked then
            lastOpen = tick()
            Q.submergedOpenDialog(npc)
        end
    end
    return clicked
end

-- Đổi God's Chalice + 10 Conjured Cocoa lấy Sweet Chalice ở Sweet Crafter
function Q.DK.craftSweetChalice()
    if tick() - Q.DK.lastCraft < 12 then return end
    Q.DK.lastCraft = tick()
    Q.DK.setStatus("Exchanging for Sweet Chalice at Sweet Crafter")
    local npc = Q.DK.findNpc("sweetcrafter")
    if not npc then
        -- NPC chưa được tải: bay tới Chocolate Land rồi tìm lại
        local root = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
        if root then
            pcall(function()
                flyTo(CFrame.new(Vector3.new(233.22, 60, -12201.23)), math.max(flySpeed, 220), function() return Q.DK.on end)
            end)
        end
        task.wait(1)
        npc = Q.DK.findNpc("sweetcrafter", true)
    end
    if npc then
        Q.DK.talk(npc, {"yes", "accept", "trade", "craft", "exchange", "okay", "ok"}, function()
            return Q.DK.refreshInv(true).sweet
        end, 18)
    else
        Q.qlog("DoughKing: không tìm thấy NPC Sweet Crafter (Chocolate Land)")
    end
    -- Dự phòng: remote thường dùng cho NPC này
    if not Q.DK.refreshInv(true).sweet then
        local commF = getCommF()
        if commF then pcall(function() commF:InvokeServer("SweetChaliceNpc") end) end
    end
end

-- Nói chuyện với drip_mama (người giữ Sweet Chalice) để triệu hồi Dough King
function Q.DK.summon()
    if tick() - Q.DK.lastSummon < 10 then return end
    Q.DK.lastSummon = tick()
    Q.DK.setStatus("Talking to drip_mama to summon Dough King")
    local npc = Q.DK.findNpc("dripmama")
    if not npc then
        local root = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
        if root then
            pcall(function()
                flyTo(CFrame.new(CAKE_PRINCE_GATE_POS + Vector3.new(0, 20, 0)), math.max(flySpeed, 220), function() return Q.DK.on end)
            end)
        end
        task.wait(1)
        npc = Q.DK.findNpc("dripmama", true)
    end
    if npc then
        Q.DK.talk(npc, {"yes", "accept", "summon", "start", "okay", "ok"}, function()
            return Q.DK.findBoss() ~= nil
        end, 18)
    else
        Q.qlog("DoughKing: không thấy NPC drip_mama")
    end
    -- Dự phòng: remote mở cổng (chỉ có tác dụng khi bạn đang giữ Sweet Chalice)
    if not Q.DK.findBoss() then
        local commF = getCommF()
        if commF then pcall(function() commF:InvokeServer("CakePrinceSpawner", true) end) end
    end
end

function Q.DK.step()
    if not World3 then
        Q.DK.setStatus("Only available in Sea 3")
        return
    end

    -- 4) Dough King đã xuất hiện -> farm/đánh boss (dùng logic Cake Prince có sẵn, nó nhận cả "Dough King")
    local boss = Q.DK.findBoss()
    if boss then
        Q.DK.sawBoss = true
        Q.DK.setStatus("Fighting Dough King")
        Q.DK.farmCake()
        return
    end
    if Q.DK.sawBoss then
        Q.DK.sawBoss = false
        Q.DK.setStatus("Dough King defeated ✅")
        if Q.DK.once then
            Q.DK.on = false
            Q.DK.stopFarms()
            if toggleUpdateFuncs["AutoDoughKingToggle"] then pcall(toggleUpdateFuncs["AutoDoughKingToggle"], false) end
            return
        end
    end

    -- 1) Chưa có Sweet Chalice
    local inv = Q.DK.refreshInv(false)
    if not Q.DK.invGood then
        -- Chưa đọc được kho đồ: thử lại vài lần, nếu vẫn không được thì KHÔNG kẹt mãi ở đây.
        Q.DK.invFail = (Q.DK.invFail or 0) + 1
        if Q.DK.invFail <= 3 then
            Q.DK.setStatus("Đang đọc kho đồ... (" .. Q.DK.invFail .. "/3)")
            Q.DK.invAt = 0
            return
        end
        Q.DK.invUnknown = true
    else
        Q.DK.invFail = 0
        Q.DK.invUnknown = false
    end
    -- Không đọc được số vật liệu: thử đổi Sweet Chalice thẳng ở NPC (server tự kiểm tra đủ đồ chưa),
    -- mỗi 90 giây một lần; không đủ thì đi farm tiếp như bình thường.
    if Q.DK.invUnknown and not inv.sweet and tick() - (Q.DK.lastBlindCraft or 0) > 90 then
        Q.DK.lastBlindCraft = tick()
        Q.DK.stopFarms()
        Q.DK.setStatus("Không đọc được kho đồ — thử đổi Sweet Chalice trực tiếp")
        Q.DK.craftSweetChalice()
        return
    end
    if not inv.sweet then
        if inv.gods >= 1 and inv.cocoa >= 10 then
            Q.DK.stopFarms()
            Q.DK.craftSweetChalice()
        elseif inv.cocoa < 10 then
            Q.DK.setStatus(("Farm Conjured Cocoa %d/10"):format(inv.cocoa))
            Q.DK.farmCocoa()
        else
            Q.DK.setStatus("Missing God's Chalice -> running Elite Hunter to obtain one")
            Q.DK.farmElite()
        end
        return
    end

    -- 2) Có Sweet Chalice: đủ 500 quái chưa?
    if isCakePrinceReady then
        Q.DK.stopFarms()
        Q.DK.summon()      -- 3) nói chuyện drip_mama
    else
        local left = EH.cakeLeft
        Q.DK.setStatus(left and ("Farm Cake Land: còn " .. left .. "/500 quái") or "Farming Cake Land (counting 500 mobs)")
        Q.DK.farmCake()
    end
end

function Q.DK.loop()
    if Q.DK.running then return end
    Q.DK.running = true
    while Q.DK.on do
        task.wait(1.5)
        local okRun, err = pcall(Q.DK.step)
        if not okRun then Q.qlog("DoughKing: lỗi", tostring(err)) end
    end
    Q.DK.running = false
    if Q.DK.status ~= "Dough King defeated ✅" then Q.DK.setStatus("Disabled") end
end

-- (Đã bỏ thẻ trạng thái "Dough King: ..." trên menu; trạng thái vẫn hiện ở thẻ "Farming" đầu tab.)

-- Kiểm tra đủ nguyên liệu triệu hồi Dough King:
--   Cần Sweet Chalice (hoặc God's Chalice x1 + Conjured Cocoa x10 để đổi) và đủ 500 quái Cake Land.
function Q.DK.checkMaterials()
    local inv = Q.DK.refreshInv(true)
    local ready, msg
    if inv.sweet then
        ready, msg = true, "Đã có Sweet Chalice — đủ nguyên liệu triệu hồi Dough King"
    elseif inv.gods >= 1 and inv.cocoa >= 10 then
        ready, msg = true, ("Đủ nguyên liệu đổi Sweet Chalice (God's Chalice %d, Conjured Cocoa %d/10)"):format(inv.gods, inv.cocoa)
    else
        local lack = {}
        if inv.gods < 1 then lack[#lack + 1] = "thiếu God's Chalice (0/1)" end
        if inv.cocoa < 10 then lack[#lack + 1] = ("thiếu Conjured Cocoa (%d/10)"):format(inv.cocoa) end
        ready, msg = false, "CHƯA đủ nguyên liệu: " .. table.concat(lack, ", ")
    end
    print("[DoughKing] " .. msg)
    pcall(function()
        game:GetService("StarterGui"):SetCore("SendNotification", {
            Title = "Dough King", Text = msg, Duration = 8,
        })
    end)
    return ready, msg
end
_G.CheckDoughKing = function() return Q.DK.checkMaterials() end

createToggleFeature(farmPage, "AutoDoughKingToggle", "Auto Dough King",
    "Complete the Sweet Chalice task → defeat 500 mobs in Cake Land → talk to drip_mama → defeat Dough King (Sea 3)",
    32, false, function(state)
    Q.DK.on = state
    if state then
        if not World3 then
            Q.DK.setStatus("Only available in Sea 3")
        end
        Q.DK.sawBoss = false
        Q.DK.invAt = 0
        _G.MHSpawn(function() pcall(Q.DK.checkMaterials) end)
        _G.MHSpawn(Q.DK.loop)
    else
        Q.DK.setStatus("Disabled")
    end
end)

-- Gọi tay: _G.DoughKing(true/false)
_G.DoughKing = function(on)
    if toggleUpdateFuncs["AutoDoughKingToggle"] then pcall(toggleUpdateFuncs["AutoDoughKingToggle"], on ~= false) end
    Q.DK.on = (on ~= false)
    if Q.DK.on then _G.MHSpawn(Q.DK.loop) end
end

-- =========================================================
-- AUTO SABER (Sea 1) — tự làm chuỗi nhiệm vụ lấy kiếm Saber:
--   1) Jungle: giẫm 5 nút (plates)      2) Phòng đố Jungle: lấy đuốc (Torch)
--   3) Desert: đốt cửa gỗ bằng đuốc     4) Desert: lấy cốc (Cup)
--   5) Frozen Village: hứng nước vào cốc, đưa cho Sick Man
--   6) Pirate Village: nói chuyện Rich Man -> đánh Mob Leader -> nhận Relic
--   7) Jungle: đặt Relic vào cửa bí mật -> đánh Saber Expert -> nhận Saber
-- Tiến trình lấy từ server: CommF_:InvokeServer("ProQuestProgress") (bảng
-- UsedTorch / UsedCup / TalkedSon / KilledMob / UsedRelic). Nếu server không trả
-- bảng này, script tự dò theo vật phẩm trong túi (Torch / Cup / Relic).
-- Mọi bước đều ghi log "[Saber]" ở F9 để dễ chỉnh khi game đổi.
-- =========================================================
Q.SB = { on = false, running = false, status = "Disabled", lastStage = "", plateAt = 0, plated = false,
         lastTry = {}, bossAt = 0 }

function Q.SB.setStatus(t)
    Q.SB.status = t
end
function Q.SB.log(...)
    print("[Saber]", ...)
    pcall(Q.qlog, "Saber:", ...)
end

function Q.SB.root()
    local c = LocalPlayer.Character
    return c and c:FindFirstChild("HumanoidRootPart"), c and c:FindFirstChildOfClass("Humanoid")
end

-- Nhật ký tối đa mỗi `gap` giây cho mỗi khoá, tránh spam khi bước chạy lặp.
function Q.SB.every(key, gap)
    local now = tick()
    if now - (Q.SB.lastTry[key] or 0) < gap then return false end
    Q.SB.lastTry[key] = now
    return true
end

function Q.SB.fly(pos, sp)
    local root = Q.SB.root()
    if not root then return false end
    if typeof(pos) == "CFrame" then pos = pos.Position end
    if (root.Position - pos).Magnitude <= 8 then return true end
    pcall(function()
        flyTo(CFrame.new(pos), math.max(flySpeed or 190, sp or 220), function()
            return Q.SB.on and LocalPlayer.Character ~= nil
        end)
    end)
    return true
end

function Q.SB.progress()
    local commF = getCommF()
    if not commF then return nil end
    local ok, p = pcall(function() return commF:InvokeServer("ProQuestProgress") end)
    if ok and type(p) == "table" then return p end
    return nil
end

function Q.SB.hasTool(frag)
    frag = string.lower(frag)
    local function scan(c)
        if not c then return nil end
        for _, t in ipairs(c:GetChildren()) do
            if t:IsA("Tool") and string.find(string.lower(t.Name), frag, 1, true) then return t end
        end
    end
    return scan(LocalPlayer:FindFirstChild("Backpack")) or scan(LocalPlayer.Character)
end

function Q.SB.equip(tool)
    local _, hum = Q.SB.root()
    if tool and hum and tool.Parent ~= LocalPlayer.Character then pcall(function() hum:EquipTool(tool) end) end
end

-- Đã có Saber chưa (túi / nhân vật / kho đồ server)
function Q.SB.hasSaber()
    if Q.SB.hasTool("saber") then
        local t = Q.SB.hasTool("saber")
        if t and not string.find(string.lower(t.Name), "expert", 1, true) then return true end
    end
    local commF = getCommF()
    if commF then
        local ok, inv = pcall(function() return commF:InvokeServer("getInventory") end)
        if ok and type(inv) == "table" then
            local found = false
            local function walk(t, d)
                if d > 3 or found then return end
                for k, it in pairs(t) do
                    if type(it) == "table" then
                        local nm = it.Name or it.name or (type(k) == "string" and k or nil)
                        if type(nm) == "string" and string.lower(nm) == "saber" then found = true return end
                        walk(it, d + 1)
                    end
                end
            end
            walk(inv, 0)
            return found
        end
    end
    return false
end

-- Tìm Part/Model theo từ khoá tên trong một khu vực (mặc định workspace.Map)
function Q.SB.findAll(patterns, scope)
    local out = {}
    local root = scope or workspace:FindFirstChild("Map") or workspace
    for _, d in ipairs(root:GetDescendants()) do
        if d:IsA("BasePart") or d:IsA("Model") then
            local n = string.lower(d.Name)
            for _, p in ipairs(patterns) do
                if string.find(n, p, 1, true) then out[#out + 1] = d break end
            end
        end
    end
    return out
end

-- Quét `root` tối đa 1 lần mỗi `ttl` giây rồi dùng lại danh sách (thay vì GetDescendants toàn map ở mọi bước lặp).
-- `accept(d)` trả true cho đối tượng cần giữ; người gọi nên kiểm tra d.Parent trước khi dùng.
Q.SB._nearCache = {}
function Q.SB.nearby(key, root, ttl, accept)
    local c = Q.SB._nearCache[key]
    local now = tick()
    if c and now - c.at < ttl then return c.list end
    local list = {}
    for _, d in ipairs(root:GetDescendants()) do
        if accept(d) then list[#list + 1] = d end
    end
    Q.SB._nearCache[key] = {at = now, list = list}
    return list
end

function Q.SB.posOf(o)
    if o:IsA("BasePart") then return o.Position end
    local ok, cf = pcall(function() return o:GetPivot() end)
    return ok and cf.Position or nil
end

-- Chạm / kích hoạt một đối tượng: firetouchinterest + ProximityPrompt + ClickDetector
function Q.SB.activate(o)
    local root = Q.SB.root()
    if not root or not o then return end
    local parts = {}
    if o:IsA("BasePart") then parts[1] = o end
    for _, d in ipairs(o:GetDescendants()) do
        if d:IsA("BasePart") and #parts < 6 then parts[#parts + 1] = d end
    end
    for _, p in ipairs(parts) do
        if typeof(firetouchinterest) == "function" then
            pcall(function() firetouchinterest(root, p, 0); task.wait(0.05); firetouchinterest(root, p, 1) end)
        end
    end
    for _, d in ipairs(o:GetDescendants()) do
        if d:IsA("ProximityPrompt") and typeof(fireproximityprompt) == "function" then
            pcall(function() d.HoldDuration = 0; fireproximityprompt(d) end)
        elseif d:IsA("ClickDetector") and typeof(fireclickdetector) == "function" then
            pcall(function() fireclickdetector(d) end)
        end
    end
end

-- Bay tới đối tượng rồi kích hoạt. Trả về true nếu đã tới nơi.
function Q.SB.goAndActivate(o, hold)
    local pos = Q.SB.posOf(o)
    if not pos then return false end
    Q.SB.fly(pos + Vector3.new(0, 3, 0))
    Q.SB.activate(o)
    task.wait(hold or 0.6)
    return true
end

-- Nói chuyện NPC (không phụ thuộc Q.DK.on). Bấm các nút hội thoại phù hợp tới khi stopFn() hoặc hết giờ.
function Q.SB.talk(npc, words, stopFn, maxSec)
    local pos = Q.SB.posOf(npc)
    if not pos then return false end
    Q.SB.fly(pos + Vector3.new(0, 3, 0))
    pcall(Q.submergedOpenDialog, npc)
    local t0, lastClick, lastOpen, clicked = tick(), 0, tick(), false
    while Q.SB.on and tick() - t0 < (maxSec or 12) do
        task.wait(0.3)
        if stopFn and stopFn() then return true end
        local btn
        for _, w in ipairs(words) do
            local okB, b = pcall(Q.submergedFindButton, w)
            if okB and b then btn = b break end
        end
        if btn then
            if tick() - lastClick > 0.8 then
                lastClick = tick(); clicked = true
                pcall(Q.submergedClickGui, btn)
            end
        elseif tick() - lastOpen > 2.5 and not clicked then
            lastOpen = tick()
            pcall(Q.submergedOpenDialog, npc)
        end
    end
    return clicked
end

-- Gọi remote quest, thử lần lượt các biến thể tên; trả về kết quả đầu tiên khác nil
function Q.SB.invoke(variants)
    local commF = getCommF()
    if not commF then return nil end
    for _, args in ipairs(variants) do
        local ok, r = pcall(function() return commF:InvokeServer(table.unpack(args)) end)
        Q.SB.log("remote", table.concat((function() local t = {} for i, a in ipairs(args) do t[i] = tostring(a) end return t end)(), ","), "->", tostring(r))
        if ok and r ~= nil then return r end
    end
    return nil
end

-- ---------- Từng bước ----------

-- 1) Giẫm các nút ở Jungle
function Q.SB.doPlates()
    Q.SB.setStatus("Jungle: giẫm các nút (plates)")
    local jungle = workspace:FindFirstChild("Map") and workspace.Map:FindFirstChild("Jungle")
    local plates = {}
    if jungle then
        local qp = jungle:FindFirstChild("QuestPlates")
        local scope = qp or jungle
        for _, o in ipairs(Q.SB.findAll({"plate", "button"}, scope)) do
            if o:IsA("BasePart") then plates[#plates + 1] = o end
        end
    end
    if #plates == 0 then
        Q.SB.log("không thấy plates trong Map.Jungle (có thể chưa tải) — bay tới giữa Jungle")
        Q.SB.fly(Vector3.new(-1250, 40, 360))
        return false
    end
    for _, p in ipairs(plates) do
        if not Q.SB.on then return false end
        Q.SB.goAndActivate(p, 0.7)
    end
    Q.SB.plated = true
    return true
end

-- 2) Lấy đuốc trong phòng đố Jungle
function Q.SB.doTorch()
    -- Đuốc CHỈ hợp lệ khi nhặt ở phòng đố Jungle (người dùng xác nhận toạ độ). Không gọi remote từ xa.
    local TORCH = Vector3.new(-1679.05, 20.55, 170.33)
    Q.SB.setStatus("Jungle: nhặt đuốc ở phòng đố")
    local root = Q.SB.root()
    if not root then return false end

    if (root.Position - TORCH).Magnitude > 6 then
        Q.SB.torchAt = nil
        Q.SB.fly(TORCH)
        -- tween bỏ qua khi <=10 stud nên đặt thẳng vào điểm đứng
        local r2 = Q.SB.root()
        if r2 and (r2.Position - TORCH).Magnitude < 16 then
            pcall(function() r2.CFrame = CFrame.new(TORCH) * (r2.CFrame - r2.CFrame.Position) end)
            r2.AssemblyLinearVelocity = Vector3.new(0, 0, 0)
        end
        return false
    end

    -- Đã tới điểm nhặt đuốc: đứng yên, kích hoạt mọi đối tượng "torch" trong 15 stud
    Q.SB.torchAt = Q.SB.torchAt or tick()
    local torchList = Q.SB.nearby("torch", workspace, 3, function(d)
        if (d:IsA("BasePart") or d:IsA("Model")) and string.find(string.lower(d.Name), "torch", 1, true)
            and not (LocalPlayer.Character and d:IsDescendantOf(LocalPlayer.Character))
            and not d:IsDescendantOf(LocalPlayer) then
            local pos = Q.SB.posOf(d)
            return pos ~= nil and (pos - TORCH).Magnitude <= 15
        end
        return false
    end)
    for _, d in ipairs(torchList) do
        if d.Parent then Q.SB.activate(d) end
    end
    if Q.SB.every("torchLog", 20) then
        Q.SB.log("đang đứng ở điểm nhặt đuốc; có tool torch =", tostring(Q.SB.hasTool("torch") ~= nil))
    end
    -- Nhặt đuốc bằng cách đi tới sát tường: đứng đủ 3 giây rồi coi như xong
    if tick() - Q.SB.torchAt >= 3 and Q.SB.hasTool("torch") then
        Q.SB.torchOk = true
        Q.SB.log("đã nhặt đuốc ở phòng đố")
        return true
    end
    return false
end

-- 3) Đốt cửa gỗ ở Desert bằng đuốc
-- Chẩn đoán cửa gỗ + đuốc: in ra F9 và tự copy vào clipboard (nếu executor hỗ trợ) để gửi cho dev.
function Q.SB.dumpDoor(tool, near)
    local out = {"=== SABER DOOR DEBUG ==="}
    local function add(t) out[#out + 1] = t end
    local p = Q.SB.progress()
    if p then
        local kv = {}
        for k, v in pairs(p) do kv[#kv + 1] = tostring(k) .. "=" .. tostring(v) end
        add("ProQuestProgress: " .. table.concat(kv, ", "))
    else
        add("ProQuestProgress: (không trả bảng)")
    end
    add("Torch tool: " .. tostring(tool and tool.Name) .. " | Parent=" .. tostring(tool and tool.Parent and tool.Parent.Name)
        .. " | RequiresHandle=" .. tostring(tool and tool.RequiresHandle) .. " | ToolTip=" .. tostring(tool and tool.ToolTip))
    if tool then
        local n = 0
        for _, d in ipairs(tool:GetDescendants()) do
            n = n + 1
            if n > 25 then break end
            add("  tool> " .. d.ClassName .. " " .. d.Name)
        end
        local attrs = {}
        for k, v in pairs(tool:GetAttributes()) do attrs[#attrs + 1] = tostring(k) .. "=" .. tostring(v) end
        if #attrs > 0 then add("  tool attrs: " .. table.concat(attrs, ", ")) end
    end
    local root = Q.SB.root()
    add("Vị trí nhân vật: " .. (root and tostring(root.Position) or "?"))
    local n = 0
    for _, d in ipairs(near) do
        n = n + 1
        if n > 40 then break end
        local kids = {}
        for _, c in ipairs(d:GetChildren()) do kids[#kids + 1] = c.ClassName end
        add(("  part> %s [%s] parent=%s collide=%s transp=%s mat=%s pos=%s kids=%s"):format(
            d.Name, d.ClassName, tostring(d.Parent and d.Parent.Name), tostring(d.CanCollide),
            tostring(d.Transparency), tostring(d.Material), tostring(d.Position), table.concat(kids, "/")))
    end
    local text = table.concat(out, "\n")
    print(text)
    if typeof(setclipboard) == "function" then
        pcall(function() setclipboard(text) end)
        pcall(function()
            game:GetService("StarterGui"):SetCore("SendNotification", {
                Title = "Auto Saber", Text = "Đã copy log cửa gỗ vào clipboard — dán gửi dev", Duration = 8 })
        end)
    end
end

function Q.SB.doBurn()
    Q.SB.setStatus("Desert: đốt cửa gỗ bằng đuốc")
    local tool = Q.SB.hasTool("torch")
    if not tool then return end
    Q.SB.equip(tool)

    -- Vị trí cửa gỗ cần đốt (do người dùng xác nhận bằng ảnh + toạ độ).
    -- DOOR = đúng điểm đứng của người chơi trước cửa (toạ độ nhân vật), nên bay thẳng tới đó, không cộng thêm độ cao.
    local DOOR = Vector3.new(1122.85, -0.08, 4388.49)
    local root = Q.SB.root()
    if not root then return end
    if (root.Position - DOOR).Magnitude > 14 then
        Q.SB.setStatus("Desert: bay tới cửa gỗ để đốt")
        -- Bay tới gần rồi đặt chính xác vào điểm đứng (tween bỏ qua khoảng cách <=10 nên đặt CFrame trực tiếp)
        Q.SB.fly(DOOR + Vector3.new(0, 6, 0))
        local r2 = Q.SB.root()
        if r2 and (r2.Position - DOOR).Magnitude < 14 then
            pcall(function() r2.CFrame = CFrame.new(DOOR) * (r2.CFrame - r2.CFrame.Position) end)
            r2.AssemblyLinearVelocity = Vector3.new(0, 0, 0)
        end
        return
    end

    -- Chỉ gọi remote thử tối đa mỗi 20 giây (tránh spam server)
    if Q.SB.every("burnRemote", 25) then
        -- Thử nhiều tên lệnh có thể dùng cho bước đốt cửa; kết quả nào khác nil được ghi log "[Saber] remote ..."
        local names = {"DrinkTorch", "UseTorch", "BurnDoor", "DesertBurn", "Torch", "Burn", "TorchDoor", "UseTorchDoor", "PlaceTorch"}
        local variants = {}
        for _, n in ipairs(names) do variants[#variants + 1] = {"ProQuestProgress", n} end
        Q.SB.invoke(variants)
    end

    -- Quét vị trí đứng quanh cửa (mỗi lượt một vị trí) vì đuốc có thể chỉ cháy ở đúng điểm chạm
    Q.SB.burnIdx = (Q.SB.burnIdx or 0) % 9 + 1
    local OFFS = {Vector3.new(0, 0, 0), Vector3.new(-2, 0, 0), Vector3.new(2, 0, 0), Vector3.new(0, 0, -2), Vector3.new(0, 0, 2),
                  Vector3.new(0, 0, -4), Vector3.new(0, 0, 4), Vector3.new(-4, 0, 0), Vector3.new(4, 0, 0)}
    pcall(function()
        local r = Q.SB.root()
        if r then
            r.CFrame = CFrame.new(DOOR + OFFS[Q.SB.burnIdx]) * (r.CFrame - r.CFrame.Position)
            r.AssemblyLinearVelocity = Vector3.new(0, 0, 0)
        end
    end)

    -- Kích hoạt mọi ProximityPrompt / ClickDetector trong 25 stud quanh cửa (toàn workspace, không chỉ Map)
    if Q.SB.every("burnPrompts", 5) then
        local cnt = 0
        for _, d in ipairs(workspace:GetDescendants()) do
            if d:IsA("ProximityPrompt") or d:IsA("ClickDetector") then
                local par = d.Parent
                local pos = par and (par:IsA("BasePart") and par.Position or (par:IsA("Attachment") and par.WorldPosition))
                if pos and (pos - DOOR).Magnitude <= 25 then
                    cnt = cnt + 1
                    Q.SB.log("kích hoạt", d.ClassName, d.Name, "trên", par.Name, "action=" .. tostring(d.ClassName == "ProximityPrompt" and d.ActionText or ""))
                    if d:IsA("ProximityPrompt") and typeof(fireproximityprompt) == "function" then
                        pcall(function() d.HoldDuration = 0; fireproximityprompt(d) end)
                    elseif typeof(fireclickdetector) == "function" then
                        pcall(function() fireclickdetector(d) end)
                    end
                end
            end
        end
        if cnt == 0 then Q.SB.log("không có ProximityPrompt/ClickDetector nào trong 25 stud quanh cửa") end
    end

    -- Gửi phím tương tác thông dụng (E/F) nếu cửa dùng ProximityPrompt kiểu phím
    pcall(function()
        local vim = game:GetService("VirtualInputManager")
        for _, key in ipairs({Enum.KeyCode.E, Enum.KeyCode.F}) do
            vim:SendKeyEvent(true, key, false, game); task.wait(0.05); vim:SendKeyEvent(false, key, false, game)
        end
    end)

    -- Liệt kê các Part quanh cửa (bán kính 20 stud) để chạm bằng đuốc + ghi log tên để chỉnh sau.
    local near, names, seen = {}, {}, {}
    local mapF = workspace:FindFirstChild("Map") or workspace
    local nearList = Q.SB.nearby("burnNear", mapF, 3, function(d)
        return d:IsA("BasePart") and (d.Position - DOOR).Magnitude <= 20
    end)
    for _, d in ipairs(nearList) do
        if d.Parent then
            near[#near + 1] = d
            local key = d.Name .. "/" .. tostring(d.Parent and d.Parent.Name)
            if not seen[key] and #names < 15 then seen[key] = true; names[#names + 1] = key end
        end
    end
    if Q.SB.every("burnNames", 30) then
        Q.SB.log("Part gần cửa gỗ:", table.concat(names, ", "))
    end

    -- Quay mặt về phía cửa: lấy Part gần tâm cửa nhất (ưu tiên tên burn/door/wood/fire)
    local face, fd = nil, math.huge
    for _, d in ipairs(near) do
        local n = string.lower(d.Name)
        local bonus = (string.find(n, "burn", 1, true) or string.find(n, "door", 1, true)
            or string.find(n, "wood", 1, true) or string.find(n, "fire", 1, true)) and 8 or 0
        local dist = (d.Position - DOOR).Magnitude - bonus
        if dist < fd then face, fd = d, dist end
    end
    if face then
        pcall(function()
            local flat = Vector3.new(face.Position.X, root.Position.Y, face.Position.Z)
            if (flat - root.Position).Magnitude > 0.5 then root.CFrame = CFrame.lookAt(root.Position, flat) end
        end)
    end

    -- Dùng đuốc: Activate + chạm Handle vào từng Part quanh cửa + kích hoạt prompt/click
    local handle = tool:FindFirstChild("Handle") or tool:FindFirstChildWhichIsA("BasePart")
    if Q.SB.every("burnDump", 60) then Q.SB.dumpDoor(tool, near) end

    -- (a) Bắn mọi Remote nằm trong chính cây đuốc (nếu đuốc có script riêng)
    if Q.SB.every("burnToolRemotes", 15) then
        for _, d in ipairs(tool:GetDescendants()) do
            if d:IsA("RemoteEvent") then pcall(function() d:FireServer() end)
            elseif d:IsA("RemoteFunction") then pcall(function() d:InvokeServer() end) end
        end
    end
    -- (b) Đi bộ ép sát vào cửa (đuốc cần chạm vật lý thật)
    pcall(function()
        local _, hum = Q.SB.root()
        if hum and face then hum:MoveTo(face.Position) end
    end)
    -- (c) Click chuột thật qua VirtualInputManager (kích Tool.Activated giống người chơi)
    pcall(function()
        local vim = game:GetService("VirtualInputManager")
        local cam = workspace.CurrentCamera
        local vp = cam and cam.ViewportSize or Vector2.new(800, 600)
        vim:SendMouseButtonEvent(vp.X / 2, vp.Y / 2, 0, true, game, 1)
        task.wait(0.15)
        vim:SendMouseButtonEvent(vp.X / 2, vp.Y / 2, 0, false, game, 1)
    end)
    pcall(function() tool:Activate() end)
    for _, d in ipairs(near) do
        if handle and typeof(firetouchinterest) == "function" then
            pcall(function() firetouchinterest(handle, d, 0); firetouchinterest(handle, d, 1) end)
        end
        for _, c in ipairs(d:GetChildren()) do
            if c:IsA("ProximityPrompt") and typeof(fireproximityprompt) == "function" then
                pcall(function() c.HoldDuration = 0; fireproximityprompt(c) end)
            elseif c:IsA("ClickDetector") and typeof(fireclickdetector) == "function" then
                pcall(function() fireclickdetector(c) end)
            end
        end
    end
    -- Giả lập click chuột (tool có thể cần Activate bằng chuột thật)
    pcall(function()
        if VirtualUser then
            VirtualUser:Button1Down(Vector2.new(0, 0), workspace.CurrentCamera.CFrame)
            task.wait(0.1)
            VirtualUser:Button1Up(Vector2.new(0, 0), workspace.CurrentCamera.CFrame)
        end
    end)
    task.wait(1.2)
end

-- 4) Lấy cốc ở Desert
function Q.SB.doCup()
    Q.SB.setStatus("Desert: lấy cốc (Cup)")
    if Q.SB.hasTool("cup") then return true end
    Q.SB.invoke({ {"ProQuestProgress", "GetCup"} })
    if Q.SB.hasTool("cup") then return true end
    local desert = workspace:FindFirstChild("Map") and workspace.Map:FindFirstChild("Desert")
    local cands = desert and Q.SB.findAll({"cup"}, desert) or {}
    for _, o in ipairs(cands) do
        if Q.SB.goAndActivate(o, 0.8) and Q.SB.hasTool("cup") then return true end
    end
    return Q.SB.hasTool("cup") ~= nil
end

-- 5) Hứng nước ở Frozen Village rồi đưa cho Sick Man
function Q.SB.doWaterAndSickMan()
    local cup = Q.SB.hasTool("cup")
    if cup then
        Q.SB.equip(cup)
        Q.SB.setStatus("Frozen Village: hứng nước vào cốc")
        Q.SB.invoke({ {"ProQuestProgress", "FillCup", cup}, {"ProQuestProgress", "FillCup"} })
        local frozen = workspace:FindFirstChild("Map") and workspace.Map:FindFirstChild("Frozen")
        for _, o in ipairs(frozen and Q.SB.findAll({"drip", "water", "stalactite"}, frozen) or {}) do
            Q.SB.goAndActivate(o, 1.2)
        end
    end
    Q.SB.setStatus("Frozen Village: đưa cốc cho Sick Man")
    Q.SB.invoke({ {"ProQuestProgress", "SickMan"} })
    local npc = Q.DK.findNpc("sickman") or Q.DK.findNpc("sick")
    if npc then
        Q.SB.talk(npc, {"help", "yes", "accept", "ok"}, nil, 10)
    else
        Q.SB.fly(Vector3.new(1100, 120, -1250))
    end
end

-- 6) Rich Man (Pirate Village): lần 1 nghe kể bị cướp, lần 2 sau khi diệt Mob Leader thì nhận Relic
function Q.SB.doRichMan()
    Q.SB.setStatus("Pirate Village: nói chuyện Rich Man")
    Q.SB.invoke({ {"ProQuestProgress", "RichSon"} })
    local npc = Q.DK.findNpc("richman") or Q.DK.findNpc("rich")
    if npc then
        Q.SB.talk(npc, {"yes", "ok", "accept", "help"}, nil, 10)
    else
        Q.SB.fly(Vector3.new(-1150, 25, 3850))
    end
end

-- Đánh boss bằng vòng Auto Farm Boss có sẵn
function Q.SB.fightBoss(name)
    if _G.EliteHunter then Q.DK.stopFarms() end
    if selectedBossTarget ~= name or selectedFarmTarget ~= "Farm Boss" or not autoFarmEnabled then
        Q.DK.stopFarms()
        selectedBossTarget = name
        selectedFarmTarget = "Farm Boss"
        pcall(function() bossDropdownLabel.Text = "👑 Boss: " .. name end)
        autoFarmEnabled = true
        Q.SB.log("bật Auto Farm Boss ->", name)
    end
end

function Q.SB.stopBoss()
    if selectedFarmTarget == "Farm Boss" and autoFarmEnabled then
        autoFarmEnabled = false
        if toggleUpdateFuncs["AutoFarmBossToggle"] then pcall(toggleUpdateFuncs["AutoFarmBossToggle"], false) end
    end
end

-- 7) Đặt Relic vào cửa bí mật ở Jungle
function Q.SB.relicTool()
    return Q.SB.hasTool("relic") or Q.SB.hasTool("cross") or Q.SB.hasTool("key")
end

function Q.SB.doRelic()
    -- Cửa bí mật có hình chữ thập (người dùng xác nhận toạ độ + ảnh), cạnh phòng Saber Expert.
    local DOOR = Vector3.new(-1460.58, 42.45, 47.87)
    Q.SB.setStatus("Jungle: đặt Relic mở cửa bí mật")
    local relic = Q.SB.relicTool()
    if relic then Q.SB.equip(relic) end
    local root = Q.SB.root()
    if not root then return end

    if (root.Position - DOOR).Magnitude > 8 then
        Q.SB.fly(DOOR)
        local r2 = Q.SB.root()
        if r2 and (r2.Position - DOOR).Magnitude < 16 then
            pcall(function() r2.CFrame = CFrame.new(DOOR) * (r2.CFrame - r2.CFrame.Position) end)
            r2.AssemblyLinearVelocity = Vector3.new(0, 0, 0)
        end
        return
    end

    if Q.SB.every("relicRemote", 15) then
        Q.SB.invoke({ {"ProQuestProgress", "PlaceRelic"} })
    end

    -- Kích hoạt mọi prompt/click/part có tên liên quan trong 20 stud quanh cửa
    local handle = relic and (relic:FindFirstChild("Handle") or relic:FindFirstChildWhichIsA("BasePart"))
    local root2 = Q.SB.root()
    local relicList = Q.SB.nearby("relicDoor", workspace, 3, function(d)
        local isP = d:IsA("ProximityPrompt") or d:IsA("ClickDetector")
        if isP or d:IsA("BasePart") then
            local par = isP and d.Parent or d
            local pos = par and par:IsA("BasePart") and par.Position
            return pos and (pos - DOOR).Magnitude <= 20 and not (LocalPlayer.Character and d:IsDescendantOf(LocalPlayer.Character)) or false
        end
        return false
    end)
    for _, d in ipairs(relicList) do
        if d.Parent then
            if d:IsA("ProximityPrompt") and typeof(fireproximityprompt) == "function" then
                pcall(function() d.HoldDuration = 0; fireproximityprompt(d) end)
            elseif d:IsA("ClickDetector") and typeof(fireclickdetector) == "function" then
                pcall(function() fireclickdetector(d) end)
            elseif d:IsA("BasePart") and handle and typeof(firetouchinterest) == "function" then
                pcall(function() firetouchinterest(handle, d, 0); firetouchinterest(handle, d, 1) end)
            end
        end
    end
    if relic then pcall(function() relic:Activate() end) end
    if Q.SB.every("relicLog", 20) then Q.SB.log("đang đặt Relic tại cửa bí mật; tool =", tostring(relic and relic.Name)) end
    task.wait(1)
end

function Q.SB.finish(msg)
    Q.SB.setStatus(msg)
    Q.SB.log(msg)
    Q.SB.stopBoss()
    Q.SB.on = false
    if toggleUpdateFuncs["AutoSaberToggle"] then pcall(toggleUpdateFuncs["AutoSaberToggle"], false) end
end

function Q.SB.step()
    if not World1 then Q.SB.setStatus("Chỉ có ở Sea 1 (First Sea)") return end
    local lv = 0
    pcall(function() lv = LocalPlayer.Data.Level.Value end)
    if lv > 0 and lv < 200 then Q.SB.setStatus("Cần Lv 200+ (hiện Lv " .. lv .. ")") return end
    if Q.SB.hasSaber() then Q.SB.finish("Đã có Saber ✅") return end

    -- Mọi bước Saber đều ở bên ngoài: đang ở đảo dưới nước thì bay ra qua xoáy nước trước.
    do
        local r0 = Q.SB.root()
        if r0 and Q.inUnderwaterCity(r0) then
            Q.SB.setStatus("Đang ở đảo dưới nước — bay ra qua xoáy nước...")
            local t0 = tick()
            while Q.SB.on and tick() - t0 < 120 do
                local r = Q.SB.root()
                if not r or not Q.inUnderwaterCity(r) then break end
                if not Q.leaveUnderwaterCity(r) then break end
                task.wait(0.25)
            end
            return
        end
    end

    local p = Q.SB.progress()
    local stage
    if p then
        if not p.UsedTorch then stage = "torch"
        elseif not p.UsedCup then stage = "cup"
        elseif not p.TalkedSon then stage = "rich1"
        elseif not p.KilledMob then stage = "mob"
        elseif not p.UsedRelic then stage = "relic"
        else stage = "boss" end
    else
        -- Không có bảng tiến trình: suy ra từ vật phẩm trong túi
        if Q.SB.relicTool() then stage = "relic"
        elseif Q.SB.hasTool("cup") then stage = "cup"
        elseif Q.SB.hasTool("torch") then stage = "torch"
        else stage = "torch" end
    end
    if stage ~= Q.SB.lastStage then
        Q.SB.lastStage = stage
        local dump = {}
        if p then for k, v in pairs(p) do dump[#dump + 1] = tostring(k) .. "=" .. tostring(v) end end
        Q.SB.log("giai đoạn:", stage, "| tiến trình:", table.concat(dump, ", "))
    end

    if stage ~= "mob" and stage ~= "boss" then Q.SB.stopBoss() end

    if stage == "torch" then
        if not (Q.SB.torchOk and Q.SB.hasTool("torch")) then
            Q.SB.torchOk = false
            if not Q.SB.plated then Q.SB.doPlates() end
            Q.SB.doTorch()
        else
            Q.SB.doBurn()
        end
    elseif stage == "cup" then
        if not Q.SB.hasTool("cup") then Q.SB.doCup() else Q.SB.doWaterAndSickMan() end
    elseif stage == "rich1" then
        Q.SB.doRichMan()
    elseif stage == "mob" then
        Q.SB.setStatus("Đánh Mob Leader (Lv 120)")
        Q.SB.fightBoss("Mob Leader")
    elseif stage == "relic" then
        if not Q.SB.relicTool() then
            Q.SB.stopBoss()
            Q.SB.doRichMan()   -- lần 2: nhận Relic
        end
        if Q.SB.relicTool() then Q.SB.doRelic() end
    else
        Q.SB.setStatus("Đánh Saber Expert (Lv 200)")
        Q.SB.fightBoss("Saber Expert")
    end
end

function Q.SB.loop()
    if Q.SB.running then return end
    Q.SB.running = true
    while Q.SB.on do
        task.wait(1.5)
        local ok, err = pcall(Q.SB.step)
        if not ok then Q.SB.log("lỗi:", tostring(err)) end
    end
    Q.SB.running = false
    if Q.SB.status ~= "Đã có Saber ✅" then Q.SB.setStatus("Disabled") end
end

createToggleFeature(farmPage, "AutoSaberToggle", "Auto Saber",
    "Sea 1: tự làm chuỗi nhiệm vụ Saber (plates Jungle → đuốc → cốc nước → Rich Man → Saber Expert)",
    33, false, function(state)
    Q.SB.on = state
    if state then
        Q.SB.lastStage = ""
        _G.MHSpawn(Q.SB.loop)
    else
        Q.SB.stopBoss()
        Q.SB.setStatus("Disabled")
    end
end)

_G.AutoSaber = function(on)
    if toggleUpdateFuncs["AutoSaberToggle"] then pcall(toggleUpdateFuncs["AutoSaberToggle"], on ~= false) end
    Q.SB.on = (on ~= false)
    if Q.SB.on then _G.MHSpawn(Q.SB.loop) end
end

-- =========================================================
-- HIỆN TRẠNG THÁI XUỐNG ĐẢO DƯỚI NƯỚC (SEA 3)
-- Thẻ trạng thái trong tab Auto Farm, tự cập nhật theo từng bước:
--   bay tới NPC -> nói chuyện (bước 1/2, 2/2) -> bấm Yes -> xuống đảo
-- Không tốn biến local cấp cao nhất: mọi thứ nằm trong Q.SUB.
-- =========================================================
Q.SUB = { step = "Not started", lastChange = 0, tries = 0 }

function Q.SUB.set(text)
    if Q.SUB.step ~= text then
        Q.SUB.step = text
        Q.SUB.lastChange = tick()
    end
end

-- Nghe các dòng log "Submerged: ..." đã có sẵn để biết đang ở bước nào
Q.SUB.origLog = Q.qlog
Q.qlog = function(...)
    local first = ...
    if type(first) == "string" then
        local lower = string.lower(first)
        if string.sub(first, 1, 10) == "Submerged:" then
            local n = string.match(first, "lần (%d+)")
            if n then
                Q.SUB.tries = tonumber(n) or Q.SUB.tries
                Q.SUB.set("Đang bay tới Submarine Worker (lần " .. n .. ")")
            elseif string.find(lower, "đang nói chuyện", 1, true) then
                Q.SUB.set("Đang nói chuyện với Submarine Worker")
            elseif string.find(lower, "npc nói", 1, true) then
                if string.find(lower, "ride", 1, true) or string.find(lower, "homeland", 1, true) then
                    Q.SUB.set("Bước 2/2: NPC hỏi \"Want to take a ride?\" -> chọn Yes")
                else
                    Q.SUB.set("Bước 1/2: NPC đang nói -> chọn Yes")
                end
            elseif string.find(lower, "bấm yes", 1, true) then
                Q.SUB.set("Đã bấm Yes, chờ game chuyển xuống đảo...")
            elseif string.find(lower, "đang gọi rf/submarineworkerspeak", 1, true) then
                Q.SUB.set("Đang gửi lệnh xuống Submerged Island...")
            elseif string.find(lower, "remote đã phản hồi", 1, true) then
                Q.SUB.set("Đã nhận phản hồi, đang kiểm tra vị trí...")
            elseif string.find(lower, "npc từ chối", 1, true) then
                Q.SUB.set("NPC từ chối: kiểm tra điều kiện mở khóa đảo")
            elseif string.find(lower, "xác nhận đã xuống", 1, true) then
                Q.SUB.set("Đã xuống đảo dưới nước")
            elseif string.find(lower, "chưa thấy npc", 1, true) then
                Q.SUB.set("Chưa thấy NPC Submarine Worker (đứng quá xa?)")
            elseif string.find(lower, "chưa xác nhận", 1, true) or string.find(lower, "chưa gọi được", 1, true) then
                Q.SUB.set("Chưa xuống được, đang thử lại...")
            end
        end
    end
    return Q.SUB.origLog(...)
end

-- =========================================================
-- THẺ "ĐANG FARM GÌ" (đầu tab Auto Farm)
-- Dòng 1: chế độ đang chạy + quest/nguyên liệu/boss
-- Dòng 2: mục tiêu hiện tại (tên quái, % máu, khoảng cách) + level + vị trí
-- =========================================================
Q.FS = {}

function Q.FS.mode()
    if _G.FruitPickupBusy then return "🍎 Đang nhặt trái ác quỷ", Color3.fromRGB(255, 215, 0) end
    if _G.PirateRaidBusy then return "🏴‍☠️ Đang đánh Pirate Raid (Sea 3)", Color3.fromRGB(255, 120, 80) end
    if Q.DK and Q.DK.on then
        return "🍩 Auto Dough King: " .. tostring(Q.DK.status), Color3.fromRGB(255, 180, 60)
    end
    if Q.SB and Q.SB.on then
        return "⚔️ Auto Saber: " .. tostring(Q.SB.status), Color3.fromRGB(120, 200, 255)
    end
    if _G.EliteHunter then return "👹 Elite Hunter: " .. tostring(EH.status), Color3.fromRGB(255, 120, 80) end
    if _G.TyrantFarm or _G.TyrantSummon then
        return "🦅 Tyrant of the Skies: " .. tostring(TY.status), Color3.fromRGB(255, 120, 80)
    end
    if autoChestEnabled then return "📦 Đang farm Chest (Beli/Bạc/Vàng)", Color3.fromRGB(255, 215, 0) end
    if autoFarmMaterialEnabled then
        local mat = (selectedMaterialTarget ~= "" and selectedMaterialTarget) or "chưa chọn"
        return "📦 Farm Material: " .. mat, Color3.fromRGB(90, 200, 255)
    end
    if autoFarmEnabled then
        local t = selectedFarmTarget
        if t == "Auto Level" then
            local info = "Auto Level"
            local okQ, qName, qLevel, qMob = pcall(GetQuestData)
            if okQ and qMob then
                info = ("Auto Level | Quái: %s | Quest: %s"):format(tostring(qMob), tostring(qName))
                if Q.lastCur and Q.lastTotal then
                    info = info .. (" (%d/%d)"):format(Q.lastCur, Q.lastTotal)
                end
            end
            return "⚔️ " .. info, Color3.fromRGB(90, 225, 125)
        elseif t == "Cake Prince" then
            local left = EH.cakeLeft
            local extra = (left == nil and "") or (left == 0 and " | Cổng đã mở" or (" | còn " .. left .. "/500 quái"))
            return "🎂 Farm Cake Prince" .. extra, Color3.fromRGB(255, 170, 0)
        elseif t == "Bones" then
            local step = Q.BonesFarm and Q.BonesFarm.status or "Đang tìm quái"
            return "💀 Farm Bones (Haunted Castle) | " .. tostring(step), Color3.fromRGB(200, 200, 220)
        elseif t == "Farm Boss" then
            local b = (selectedBossTarget ~= "" and selectedBossTarget) or "chưa chọn"
            return "👑 Farm Boss: " .. b, Color3.fromRGB(255, 120, 80)
        end
        return "⚔️ Farm: " .. tostring(t), Color3.fromRGB(90, 225, 125)
    end
    return "⏸ Không farm gì (tất cả đang tắt)", Color3.fromRGB(170, 170, 180)
end

-- Tên quái "đang farm" theo từng chế độ (kể cả lúc chưa có mục tiêu cụ thể, đang bay tới khu quái).
function Q.FS.expectedMob()
    local ok, name = pcall(function()
        if autoFarmMaterialEnabled then
            return nil   -- Material: tên quái lấy từ mục tiêu thực tế bên dưới
        end
        if autoFarmEnabled then
            local t = selectedFarmTarget
            if t == "Auto Level" then
                local _, _, mob = GetQuestData()
                return mob
            elseif t == "Bones" then
                local _, _, mob = GetHauntedQuestData()
                return mob
            elseif t == "Cake Prince" then
                if isCakePrinceReady then return "Cake Prince" end
                local _, _, mob = Q.GetCakeQuestData()
                return mob
            elseif t == "Farm Boss" then
                return selectedBossTarget ~= "" and selectedBossTarget or nil
            end
        end
        return nil
    end)
    return ok and name or nil
end

function Q.FS.split(raw)
    local base = string.gsub(tostring(raw), "%s*%[.-%]%s*$", "")
    local lv = string.match(tostring(raw), "%[%s*[Ll][Vv]%.?%s*(%d+)%s*%]")
    return base, lv
end

function Q.FS.esc(t)
    return (tostring(t):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end

-- Trả về (dòng quái đang farm, dòng thông tin phụ). Có RichText: tên quái in đậm màu nổi bật.
function Q.FS.target()
    local char = LocalPlayer.Character
    local root = char and char:FindFirstChild("HumanoidRootPart")
    local e = targetEnemy
    local expected = Q.FS.expectedMob()
    local line2
    local nearCount, sameName

    if typeof(e) == "Instance" and e.Parent and e:FindFirstChildOfClass("Humanoid") then
        local hum = e:FindFirstChildOfClass("Humanoid")
        local base, lv = Q.FS.split(e.Name)
        sameName = base
        line2 = "🎯 <b><font color=\"#FFD75E\">" .. Q.FS.esc(base) .. "</font></b>"
        if lv then line2 = line2 .. " <font color=\"#9BB0C8\">[Lv." .. lv .. "]</font>" end
        if hum.MaxHealth > 0 then
            local pct = math.clamp(hum.Health / hum.MaxHealth, 0, 1)
            local filled = math.floor(pct * 10 + 0.5)
            local col = pct > 0.6 and "#5BE37D" or (pct > 0.3 and "#FFC857" or "#FF6B6B")
            line2 = line2 .. "  <font color=\"" .. col .. "\">" .. string.rep("█", filled) .. string.rep("░", 10 - filled)
                .. " " .. math.floor(pct * 100 + 0.5) .. "%</font>"
        end
        local er = e:FindFirstChild("HumanoidRootPart")
        if er and root then
            line2 = line2 .. (" <font color=\"#9BB0C8\">· cách %d studs</font>"):format(math.floor((er.Position - root.Position).Magnitude))
        end
    elseif expected then
        local base = Q.FS.split(expected)
        sameName = base
        line2 = "🧭 Đang tìm / bay tới khu: <b><font color=\"#FFD75E\">" .. Q.FS.esc(base) .. "</font></b>"
    elseif type(e) == "string" and e ~= "" then
        line2 = "🧭 Đang bay tới: <b>" .. Q.FS.esc(e) .. "</b>"
    else
        line2 = "🔎 Chưa có mục tiêu (đang tìm quái / di chuyển)"
    end

    -- Số quái cùng loại đang ở gần (trong 150 studs) -> biết đàn quái có được gom đủ không
    if sameName and root then
        local ef = workspace:FindFirstChild("Enemies")
        if ef then
            local n = 0
            local lowBase = string.lower(sameName)
            for _, m in ipairs(ef:GetChildren()) do
                local mh = m:FindFirstChild("HumanoidRootPart")
                local mhum = m:FindFirstChildOfClass("Humanoid")
                if mh and mhum and mhum.Health > 0 and (mh.Position - root.Position).Magnitude <= 150
                    and string.find(string.lower(m.Name), lowBase, 1, true) then
                    n = n + 1
                end
            end
            nearCount = n
        end
    end

    local info = {}
    if nearCount then info[#info + 1] = "Quanh bạn: " .. nearCount .. " con" end
    if autoFarmEnabled and selectedFarmTarget ~= "Farm Boss" and Q.lastCur and Q.lastTotal then
        info[#info + 1] = ("Quest %d/%d"):format(Q.lastCur, Q.lastTotal)
    end
    info[#info + 1] = "Lv." .. tostring(getLevel())
    if Q.LF and Q.LF.note and Q.LF.note ~= "" then info[#info + 1] = Q.LF.note end
    local where
    if World3 and Q.submergedInside() then where = "Đảo dưới nước"
    elseif World1 then where = "Sea 1" elseif World2 then where = "Sea 2" else where = "Sea 3" end
    info[#info + 1] = where
    return line2, table.concat(info, " | ")
end

function Q.FS.makeUI()
    local card = Instance.new("Frame")
    card.Size = UDim2.new(1, 0, 0, 84)
    card.BackgroundColor3 = BANANA_CARD
    card.LayoutOrder = -1
    card.Parent = farmPage
    addCorner(card, 8)
    addStroke(card, Color3.fromRGB(90, 225, 125), 1.2)

    local l1 = Instance.new("TextLabel")
    l1.Size = UDim2.new(1, -24, 0, 26)
    l1.Position = UDim2.new(0, 12, 0, 4)
    l1.BackgroundTransparency = 1
    l1.TextSize = 13
    l1.Font = Enum.Font.GothamBold
    l1.TextXAlignment = Enum.TextXAlignment.Left
    l1.TextYAlignment = Enum.TextYAlignment.Center
    l1.TextWrapped = true
    l1.TextColor3 = Color3.fromRGB(255, 215, 0)
    l1.Text = "Farming: ..."
    l1.Parent = card

    -- Dòng tên quái đang farm (RichText: tên đậm, thanh máu, khoảng cách)
    local l2 = Instance.new("TextLabel")
    l2.Size = UDim2.new(1, -24, 0, 24)
    l2.Position = UDim2.new(0, 12, 0, 32)
    l2.BackgroundTransparency = 1
    l2.RichText = true
    l2.TextSize = 12
    l2.Font = Enum.Font.GothamMedium
    l2.TextXAlignment = Enum.TextXAlignment.Left
    l2.TextYAlignment = Enum.TextYAlignment.Center
    l2.TextTruncate = Enum.TextTruncate.AtEnd
    l2.TextColor3 = Color3.fromRGB(235, 235, 245)
    l2.Text = ""
    l2.Parent = card

    local l3 = Instance.new("TextLabel")
    l3.Size = UDim2.new(1, -24, 0, 20)
    l3.Position = UDim2.new(0, 12, 0, 58)
    l3.BackgroundTransparency = 1
    l3.TextSize = 11
    l3.Font = Enum.Font.Gotham
    l3.TextXAlignment = Enum.TextXAlignment.Left
    l3.TextTruncate = Enum.TextTruncate.AtEnd
    l3.TextColor3 = Color3.fromRGB(165, 175, 195)
    l3.Text = ""
    l3.Parent = card

    Q.FS.l1, Q.FS.l2, Q.FS.l3 = l1, l2, l3
end

Q.FS.makeUI()
_G.MHSpawn(function()
    while true do
        task.wait(0.25)
        pcall(function()
            if not Q.FS.l1 then return end
            local text, color = Q.FS.mode()
            Q.FS.l1.Text = "Farming: " .. text
            Q.FS.l1.TextColor3 = color
            local mobLine, infoLine = Q.FS.target()
            Q.FS.l2.Text = mobLine
            Q.FS.l3.Text = infoLine
        end)
    end
end)

-- =========================================================
-- AUTO START: tự xuống đảo dưới nước (Sea 3) rồi farm level
-- Đặt Q.AUTO_SUBMERGED_FARM = false nếu không muốn tự chạy khi load script.
-- Level < 2600: farm quest bình thường; tới 2600+ Auto Level tự bay tới
-- Submarine Worker, bấm Yes (2 bước) rồi farm quái dưới nước.
-- =========================================================
Q.AUTO_SUBMERGED_FARM = false   -- false: KHÔNG tự bật Auto Farm Level khi load script

_G.MHSpawn(function()
    if not Q.AUTO_SUBMERGED_FARM or not World3 then return end

    repeat
        task.wait(1)
        local ch = LocalPlayer.Character
    until game:IsLoaded() and ch and ch:FindFirstChild("HumanoidRootPart") and LocalPlayer:FindFirstChild("Data")
    task.wait(3)

    selectedFarmTarget = "Auto Level"
    autoQuestEnabled = true
    autoFarmMaterialEnabled = false
    autoFarmEnabled = true

    -- cập nhật hình ô tick trên menu
    pcall(function()
        if toggleUpdateFuncs["AutoQuestToggle"] then toggleUpdateFuncs["AutoQuestToggle"](true) end
        if toggleUpdateFuncs["AutoFarmTargetToggle"] then toggleUpdateFuncs["AutoFarmTargetToggle"](true) end
    end)

    Q.qlog("AUTO START: Auto Level + Auto Quest đã bật, level hiện tại", getLevel())
    if getLevel() >= 2600 then
        Q.qlog("AUTO START: level >= 2600 -> sẽ tự xuống đảo dưới nước")
    end
end)


-- =========================================================
-- GIAO DIỆN REDZ 3D
--  * Bóng đổ nhiều lớp dưới cửa sổ (đồng bộ vị trí/kích thước khi kéo, thu nhỏ, mở/đóng)
--  * Mỗi thẻ/nút/ô tick có lớp "gloss": sáng ở trên, tối ở dưới -> nổi khối
--  * Nhấn nút: đảo chiều ánh sáng (cảm giác lún xuống)
--  * Tab đang chọn: tấm đỏ nổi; đường sáng đỏ dưới tiêu đề
--  Mọi thứ nằm trong Q.UI3D (không tốn thêm biến local cấp cao nhất).
-- =========================================================
Q.UI3D = { shadows = {}, spread = {4, 9, 15}, alpha = {0.90, 0.93, 0.96} }

function Q.UI3D.gloss(obj, radius, topA, botA)
    if not obj or obj:FindFirstChild("Gloss3D") then return nil end
    local g = Instance.new("Frame")
    g.Name = "Gloss3D"
    g.Size = UDim2.new(1, 0, 1, 0)
    g.BackgroundColor3 = Color3.new(1, 1, 1)
    g.BorderSizePixel = 0
    g.Active = false
    g.ZIndex = 0
    local c = Instance.new("UICorner")
    c.CornerRadius = UDim.new(0, radius or 8)
    c.Parent = g
    local grad = Instance.new("UIGradient")
    grad.Rotation = 90
    grad.Color = ColorSequence.new({
        ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 255, 255)),
        ColorSequenceKeypoint.new(0.5, Color3.fromRGB(120, 120, 128)),
        ColorSequenceKeypoint.new(1, Color3.fromRGB(0, 0, 0)),
    })
    grad.Transparency = NumberSequence.new({
        NumberSequenceKeypoint.new(0, topA or 0.76),
        NumberSequenceKeypoint.new(0.22, 0.92),
        NumberSequenceKeypoint.new(0.62, 0.95),
        NumberSequenceKeypoint.new(1, botA or 0.52),
    })
    grad.Parent = g
    g.Parent = obj
    return g
end

function Q.UI3D.press(btn, glossParent)
    local g = glossParent and glossParent:FindFirstChild("Gloss3D")
    local grad = g and g:FindFirstChildOfClass("UIGradient")
    if not grad or not btn:IsA("GuiButton") then return end
    btn.MouseButton1Down:Connect(function() grad.Rotation = 270 end)   -- ánh sáng đảo chiều = nút lún
    btn.MouseButton1Up:Connect(function() grad.Rotation = 90 end)
    btn.MouseLeave:Connect(function() grad.Rotation = 90 end)
end

function Q.UI3D.radiusOf(obj, default)
    local c = obj:FindFirstChildOfClass("UICorner")
    return c and c.CornerRadius.Offset or default
end

function Q.UI3D.skin(obj)
    if obj:FindFirstChild("Gloss3D") then return end
    if obj.Name == "Gloss3D" or obj.Name == "Plate3D" then return end
    if obj:IsA("Frame") then
        if obj.BackgroundTransparency >= 0.95 then return end
        local par = obj.Parent
        local sz = obj.Size
        if par and par:IsA("ScrollingFrame") and sz.Y.Offset >= 24 then
            Q.UI3D.gloss(obj, Q.UI3D.radiusOf(obj, 8))                   -- thẻ chức năng
            -- nút bấm trong suốt phủ thẻ: ép hiệu ứng lún cho cả thẻ
            for _, ch in ipairs(obj:GetChildren()) do
                if ch:IsA("TextButton") and ch.BackgroundTransparency >= 0.95 then Q.UI3D.press(ch, obj) end
            end
            obj.ChildAdded:Connect(function(ch)
                if ch:IsA("TextButton") and ch.BackgroundTransparency >= 0.95 then Q.UI3D.press(ch, obj) end
            end)
        elseif sz.X.Offset == 20 and sz.Y.Offset == 20 then
            Q.UI3D.gloss(obj, 5, 0.6, 0.45)                              -- ô tick
        end
    elseif obj:IsA("TextButton") or obj:IsA("TextBox") then
        if obj.BackgroundTransparency < 0.95 then
            Q.UI3D.gloss(obj, Q.UI3D.radiusOf(obj, 6), 0.8, 0.6)
            Q.UI3D.press(obj, obj)
        end
    end
end

function Q.UI3D.syncShadow()
    local P, S = mainFrame.Position, mainFrame.Size
    for i, sh in ipairs(Q.UI3D.shadows) do
        local e = Q.UI3D.spread[i]
        sh.Position = UDim2.new(P.X.Scale, P.X.Offset - e, P.Y.Scale, P.Y.Offset - e + 8)
        sh.Size = UDim2.new(S.X.Scale, S.X.Offset + e * 2, S.Y.Scale, S.Y.Offset + e * 2)
        sh.Visible = mainFrame.Visible
    end
end

function Q.UI3D.init()
    -- 1) bóng đổ nhiều lớp
    for i = 1, 3 do
        local sh = Instance.new("Frame")
        sh.Name = "Shadow3D_" .. i
        sh.BackgroundColor3 = Color3.new(0, 0, 0)
        sh.BackgroundTransparency = Q.UI3D.alpha[i]
        sh.BorderSizePixel = 0
        sh.Active = false
        sh.ZIndex = 0
        local c = Instance.new("UICorner")
        c.CornerRadius = UDim.new(0, 12 + Q.UI3D.spread[i])
        c.Parent = sh
        local sc = Instance.new("UIScale")
        sc.Name = "ShadowScale"
        sc.Parent = sh
        sh.Parent = screenGui
        Q.UI3D.shadows[i] = sh
    end
    Q.UI3D.syncShadow()
    for _, prop in ipairs({"Position", "Size", "Visible"}) do
        mainFrame:GetPropertyChangedSignal(prop):Connect(Q.UI3D.syncShadow)
    end
    local ms = mainFrame:FindFirstChild("MenuScale")
    if ms then
        ms:GetPropertyChangedSignal("Scale"):Connect(function()
            for _, sh in ipairs(Q.UI3D.shadows) do sh.ShadowScale.Scale = ms.Scale end
        end)
    end

    -- 2) tiêu đề: đường sáng đỏ + chiều sâu
    Q.UI3D.gloss(header, 12, 0.82, 0.55)
    local hl = header:FindFirstChild("HeaderLine")
    if hl then
        hl.Size = UDim2.new(1, 0, 0, 2)
        hl.Position = UDim2.new(0, 0, 1, -2)
        hl.BackgroundColor3 = BANANA_YELLOW
        local g = Instance.new("UIGradient")
        g.Transparency = NumberSequence.new({
            NumberSequenceKeypoint.new(0, 1),
            NumberSequenceKeypoint.new(0.5, 0),
            NumberSequenceKeypoint.new(1, 1),
        })
        g.Parent = hl
    end
    local sg = Instance.new("UIGradient")        -- thanh bên tối dần xuống dưới
    sg.Rotation = 90
    sg.Color = ColorSequence.new(Color3.fromRGB(255, 255, 255), Color3.fromRGB(150, 150, 156))
    sg.Parent = sidebar

    -- 3) nút thu nhỏ / đóng / nút nổi mở menu
    for _, b in ipairs({closeBtn, minimizeBtn}) do
        Q.UI3D.gloss(b, 8, 0.7, 0.5)
        Q.UI3D.press(b, b)
    end
    Q.UI3D.gloss(toggleBtn, 28, 0.62, 0.4)
    Q.UI3D.press(toggleBtn, toggleBtn)

    -- 4) tab đang chọn = tấm đỏ nổi khối
    for _, data in pairs(tabs) do
        local plate = Instance.new("Frame")
        plate.Name = "Plate3D"
        plate.Size = UDim2.new(1, 14, 1, 0)
        plate.Position = UDim2.new(0, -14, 0, 0)
        plate.BackgroundColor3 = Color3.new(1, 1, 1)
        plate.BorderSizePixel = 0
        plate.Active = false
        plate.ZIndex = 0
        local c = Instance.new("UICorner"); c.CornerRadius = UDim.new(0, 8); c.Parent = plate
        local g = Instance.new("UIGradient")
        g.Rotation = 90
        g.Color = ColorSequence.new(Color3.fromRGB(255, 96, 108), Color3.fromRGB(150, 22, 34))
        g.Parent = plate
        local st = Instance.new("UIStroke")
        st.Color = Color3.fromRGB(255, 140, 150)
        st.Transparency = 0.55
        st.Thickness = 1
        st.Parent = plate
        plate.Visible = data.Page.Visible
        plate.Parent = data.Button
        data.Page:GetPropertyChangedSignal("Visible"):Connect(function()
            plate.Visible = data.Page.Visible
        end)
    end

    -- 5) toàn bộ thẻ / ô tick / nút / ô nhập hiện có + sau này tạo thêm
    local function skinLater(o)
        task.defer(function()
            if o.Parent then pcall(Q.UI3D.skin, o) end
        end)
    end
    for _, o in ipairs(pagesFolder:GetDescendants()) do Q.UI3D.skin(o) end
    pagesFolder.DescendantAdded:Connect(skinLater)
    -- hộp chọn (dropdown) nằm ngoài pagesFolder
    mainFrame.DescendantAdded:Connect(function(o)
        if o:IsA("TextButton") or o:IsA("TextBox") then skinLater(o) end
    end)
end

function Q.UI3D.run()
    do return end   -- giao diện mới phẳng, bán trong suốt: không áp lớp bóng 3D
    local okSkin, errSkin = pcall(Q.UI3D.init)
    if not okSkin then warn("[UI3D] Bỏ qua giao diện 3D do lỗi:", errSkin) end
end
Q.UI3D.run()

-- =========================================================
-- TAB SKILLS: dropdown "Select Skills <nhóm>:" – chọn phím skill tự bấm theo từng nhóm vũ khí
--   Melee: Z X C | Sword: Z X | Gun: Z X | Blox Fruit: Z X C V F
-- =========================================================
do
    local okSk, errSk = pcall(function()
        local skillsPage = createTab("Skills", "", false)
        local GROUPS = {
            {name = "Melee",      label = "Melee",      keys = {"Z", "X", "C"}},
            {name = "Sword",      label = "Sword",      keys = {"Z", "X"}},
            {name = "Gun",        label = "Gun",        keys = {"Z", "X"}},
            {name = "Blox Fruit", label = "Blox Fruit", keys = {"Z", "X", "C", "V", "F"}},
        }
        local cfg, cooldown = {}, {}
        for _, G in ipairs(GROUPS) do
            cfg[G.name] = {}
            for _, k in ipairs(G.keys) do cfg[G.name][k] = false end
        end
        _G.MHSkills = cfg

        for gi, G in ipairs(GROUPS) do
            local holder = Instance.new("Frame")
            holder.Size = UDim2.new(1, -4, 0, 0)
            holder.AutomaticSize = Enum.AutomaticSize.Y
            holder.BackgroundTransparency = 1
            holder.LayoutOrder = gi
            holder.Parent = skillsPage
            local lay = Instance.new("UIListLayout")
            lay.SortOrder = Enum.SortOrder.LayoutOrder
            lay.Padding = UDim.new(0, 3)
            lay.Parent = holder

            local header = Instance.new("TextButton")
            header.Size = UDim2.new(1, 0, 0, 32)
            header.BackgroundColor3 = Color3.fromRGB(25, 27, 34)
            header.BackgroundTransparency = 0.1
            header.BorderSizePixel = 0
            header.AutoButtonColor = false
            header.Text = ""
            header.LayoutOrder = 1
            header.Parent = holder
            addCorner(header, 6)
            addStroke(header, Color3.fromRGB(65, 68, 80), 1)

            local lbl = Instance.new("TextLabel")
            lbl.Size = UDim2.new(1, -40, 1, 0)
            lbl.Position = UDim2.new(0, 10, 0, 0)
            lbl.BackgroundTransparency = 1
            lbl.TextColor3 = Color3.fromRGB(205, 208, 218)
            lbl.TextSize = 12
            lbl.Font = Enum.Font.GothamBold
            lbl.TextXAlignment = Enum.TextXAlignment.Left
            lbl.TextTruncate = Enum.TextTruncate.AtEnd
            lbl.Parent = header

            local arrow = Instance.new("TextLabel")
            arrow.Size = UDim2.new(0, 24, 1, 0)
            arrow.Position = UDim2.new(1, -28, 0, 0)
            arrow.BackgroundTransparency = 1
            arrow.Text = ">"
            arrow.TextColor3 = Color3.fromRGB(235, 235, 240)
            arrow.TextSize = 16
            arrow.Font = Enum.Font.GothamBold
            arrow.Parent = header

            local list = Instance.new("Frame")
            list.Size = UDim2.new(1, 0, 0, 0)
            list.AutomaticSize = Enum.AutomaticSize.Y
            list.BackgroundTransparency = 1
            list.LayoutOrder = 2
            list.Visible = false
            list.Parent = holder
            local ll = Instance.new("UIListLayout")
            ll.SortOrder = Enum.SortOrder.LayoutOrder
            ll.Padding = UDim.new(0, 3)
            ll.Parent = list

            local function refreshLabel()
                local on = {}
                for _, k in ipairs(G.keys) do if cfg[G.name][k] then on[#on + 1] = k end end
                lbl.Text = "Select Skills " .. G.label .. ": " .. table.concat(on, ", ")
            end
            refreshLabel()

            for ki, k in ipairs(G.keys) do
                local b = Instance.new("TextButton")
                b.Size = UDim2.new(1, -12, 0, 28)
                b.BorderSizePixel = 0
                b.AutoButtonColor = false
                b.TextSize = 11
                b.Font = Enum.Font.GothamBold
                b.TextXAlignment = Enum.TextXAlignment.Left
                b.LayoutOrder = ki
                b.Parent = list
                addCorner(b, 5)
                local pad = Instance.new("UIPadding")
                pad.PaddingLeft = UDim.new(0, 12)
                pad.Parent = b
                local function refresh()
                    local on = cfg[G.name][k]
                    b.Text = (on and "✓  " or "□  ") .. k .. "  (" .. (on and "ON" or "OFF") .. ")"
                    b.BackgroundColor3 = on and Color3.fromRGB(55, 95, 55) or Color3.fromRGB(38, 40, 49)
                    b.TextColor3 = on and Color3.fromRGB(220, 255, 220) or Color3.fromRGB(205, 208, 218)
                end
                refresh()
                b.MouseButton1Click:Connect(function()
                    cfg[G.name][k] = not cfg[G.name][k]
                    refresh()
                    refreshLabel()
                end)
            end

            header.MouseButton1Click:Connect(function()
                list.Visible = not list.Visible
                arrow.Rotation = list.Visible and 90 or 0
            end)
        end

        -- dòng trạng thái để biết vì sao chưa bấm
        local stLbl = Instance.new("TextLabel")
        stLbl.Size = UDim2.new(1, -4, 0, 52)
        stLbl.BackgroundTransparency = 1
        stLbl.LayoutOrder = 0
        stLbl.TextWrapped = true
        stLbl.TextColor3 = Color3.fromRGB(170, 175, 190)
        stLbl.TextSize = 11
        stLbl.Font = Enum.Font.GothamMedium
        stLbl.TextXAlignment = Enum.TextXAlignment.Left
        stLbl.TextYAlignment = Enum.TextYAlignment.Top
        stLbl.Text = "Status: waiting..."
        stLbl.Parent = skillsPage

        local KEYCODE = {Z = Enum.KeyCode.Z, X = Enum.KeyCode.X, C = Enum.KeyCode.C, V = Enum.KeyCode.V, F = Enum.KeyCode.F}
        local function press(k)
            local sent = false
            if okVIM and VirtualInputManager then
                sent = pcall(function()
                    VirtualInputManager:SendKeyEvent(true, KEYCODE[k], false, game)
                    task.wait(0.06)
                    VirtualInputManager:SendKeyEvent(false, KEYCODE[k], false, game)
                end)
            end
            if not sent and typeof(keypress) == "function" and typeof(keyrelease) == "function" then
                local code = string.byte(k)
                pcall(function() keypress(code); task.wait(0.06); keyrelease(code) end)
            end
        end
        _G.MHSpawn(function()
            while task.wait(0.15) do
                local ok, err = pcall(function()
                    local anyOn = false
                    for _, G in ipairs(GROUPS) do
                        for _, k in ipairs(G.keys) do if cfg[G.name][k] then anyOn = true end end
                    end
                    if not anyOn then stLbl.Text = "Status: no key selected (open a dropdown and tick Z/X/C...)"; return end
                    local hasTarget = (targetEnemy ~= nil and targetEnemy ~= false)
                    if typeof(targetEnemy) == "Instance" and not targetEnemy.Parent then hasTarget = false end
                    if not hasTarget and _G.TyrantSummon and TY and TY.skillNow then hasTarget = true end
                    if not hasTarget then stLbl.Text = "Status: no farm target (turn on Auto Farm first)"; return end
                    local char = LocalPlayer.Character
                    local tool = char and char:FindFirstChildOfClass("Tool")
                    if not tool then stLbl.Text = "Status: no weapon equipped"; return end
                    local grp
                    for _, G in ipairs(GROUPS) do
                        if isMatchingWeaponType(tool, G.name) then grp = G; break end
                    end
                    if not grp then stLbl.Text = "Status: unknown weapon type: " .. tool.Name; return end
                    local keysOn = {}
                    for _, k in ipairs(grp.keys) do if cfg[grp.name][k] then keysOn[#keysOn + 1] = k end end
                    if #keysOn == 0 then stLbl.Text = "Status: holding " .. tool.Name .. " (" .. grp.name .. ") - no key ticked for this group"; return end
                    stLbl.Text = "Status: " .. tool.Name .. " (" .. grp.name .. ") -> " .. table.concat(keysOn, ", ")
                    for _, k in ipairs(keysOn) do
                        if tick() - (cooldown[grp.name .. k] or 0) >= 1.5 then
                            cooldown[grp.name .. k] = tick()
                            press(k)
                            task.wait(0.15)
                        end
                    end
                end)
                if not ok then stLbl.Text = "Status: error " .. tostring(err) end
                if FA and FA.gunLast then stLbl.Text = stLbl.Text .. "\nGun: " .. FA.gunLast end
            end
        end)

        tabs["Skills"].Button.LayoutOrder = 4   -- sau Config
    end)
    if not okSk then warn("[Skills] Lỗi tạo tab Skills:", errSk) end
end

-- =========================================================
--   TAB STATUS: QUÉT THÔNG TIN SERVER (thời gian, người chơi, ping/FPS,
--   sự kiện đảo, boss, trái trên đất, tiến độ Elite / Cake Prince)
-- =========================================================
do
    local okSt, errSt = pcall(function()
        local Stats = game:GetService("Stats")
        local Lighting = game:GetService("Lighting")
        local statusPage = createTab("Status", "", false)

        local rows = {}
        local order = 0
        local function nextOrder() order += 1 return order end

        local function section(text)
            local wrap = Instance.new("Frame")
            wrap.Name = "StatusSectionHeader"
            wrap.Size = UDim2.new(1, 0, 0, 22)
            wrap.BackgroundTransparency = 1
            wrap.LayoutOrder = nextOrder()
            wrap.Parent = statusPage

            local lbl = Instance.new("TextLabel")
            lbl.Size = UDim2.new(1, 0, 1, -4)
            lbl.BackgroundTransparency = 1
            lbl.Text = text
            lbl.TextColor3 = BANANA_YELLOW
            lbl.TextSize = 12
            lbl.Font = Enum.Font.GothamBold
            lbl.TextXAlignment = Enum.TextXAlignment.Center
            lbl.Parent = wrap

            local line = Instance.new("Frame")
            line.AnchorPoint = Vector2.new(0.5, 1)
            line.Position = UDim2.new(0.5, 0, 1, 0)
            line.Size = UDim2.new(1, -8, 0, 1)
            line.BackgroundColor3 = BANANA_YELLOW
            line.BackgroundTransparency = 0.35
            line.BorderSizePixel = 0
            line.Parent = wrap
        end

        local function info(key, title)
            local card = Instance.new("Frame")
            card.Size = UDim2.new(1, 0, 0, 28)
            card.BackgroundColor3 = Color3.fromRGB(31, 31, 36)
            card.BackgroundTransparency = 0.3
            card.LayoutOrder = nextOrder()
            card.Parent = statusPage
            addCorner(card, 7)
            local st = addStroke(card, BANANA_CARD_BORDER, 0.8)
            st.Transparency = 0.82

            local t = Instance.new("TextLabel")
            t.Size = UDim2.new(1, -22, 1, 0)
            t.Position = UDim2.new(0, 11, 0, 0)
            t.BackgroundTransparency = 1
            t.Text = title .. ": Scanning..."
            t.TextColor3 = Color3.fromRGB(235, 235, 240)
            t.TextSize = 11
            t.Font = Enum.Font.GothamMedium
            t.TextXAlignment = Enum.TextXAlignment.Left
            t.TextTruncate = Enum.TextTruncate.AtEnd
            t.Parent = card
            rows[key] = {Label = t, Title = title}
        end

        local function setv(key, text, good)
            local row = rows[key]
            if not row then return end
            row.Label.Text = row.Title .. ": " .. tostring(text)
            row.Label.TextColor3 = good and Color3.fromRGB(245, 245, 248) or Color3.fromRGB(190, 190, 198)
        end

        section("Status")
        info("time",    "Timer")
        info("players", "Players")
        info("net",     "Ping / FPS")
        info("sea",     "Sea & Night")
        info("moon",    "Moon")
        info("events",  "Event Islands (Mirage / Prehistoric / Kitsune)")
        info("fruits",  "Trái ác quỷ trên đất")
        info("bosses",  "Boss đang xuất hiện")
        info("elite",   "Elite Progress")
        info("cake",    "Cake Prince")
        info("me",      "Nhân vật (Level / Beli / Fragments)")

        -- FPS trung bình
        local fps, acc, frames = 60, 0, 0
        RunService.Heartbeat:Connect(function(dt)
            acc += dt frames += 1
            if acc >= 1 then fps = math.floor(frames / acc + 0.5) acc, frames = 0, 0 end
        end)

        local function fmtTime(sec)
            sec = math.floor(sec)
            return string.format("%dh %dm %ds", sec // 3600, (sec % 3600) // 60, sec % 60)
        end

        local function findIn(parentList, names)
            for _, par in ipairs(parentList) do
                for _, nm in ipairs(names) do
                    local o = par and par:FindFirstChild(nm)
                    if o then return o end
                end
            end
            return nil
        end

        local BOSS_LIST = {
            {"Rip Indra", {"rip_indra", "rip_indra True Form"}},
            {"Dough King", {"Dough King"}},
            {"Cake Prince", {"Cake Prince"}},
            {"Darkbeard", {"Darkbeard"}},
            {"Soul Reaper", {"Soul Reaper"}},
            {"Order (Law)", {"Order"}},
            {"Diablo (Elite)", {"Diablo"}},
            {"Urban (Elite)", {"Urban"}},
            {"Deandre (Elite)", {"Deandre"}},
        }

        local function scanLight()
            setv("time", fmtTime(workspace.DistributedGameTime) .. "  (server uptime)", true)

            local plrs = Players:GetPlayers()
            setv("players", string.format("%d / %d người chơi", #plrs, Players.MaxPlayers), true)

            local ping = "?"
            pcall(function() ping = math.floor(Stats.Network.ServerStatsItem["Data Ping"]:GetValue()) .. " ms" end)
            setv("net", "Ping " .. ping .. "   |   FPS " .. fps, true)

            local clock = Lighting.ClockTime
            local night = clock >= 18 or clock < 5.5
            setv("sea", string.format("Sea %d   |   %s (%.1fh)", World1 and 1 or (World2 and 2 or 3), night and "Night" or "Day", clock), night)

            local moonTxt = "Unknown"
            pcall(function()
                local sky = Lighting:FindFirstChildOfClass("Sky")
                local id = sky and tostring(sky.MoonTextureId):match("%d+")
                if id then
                    if id == "9709149431" then moonTxt = "🌕 FULL MOON"
                    else moonTxt = "Not a full moon (ID " .. id .. ")" end
                end
            end)
            setv("moon", moonTxt, string.find(moonTxt, "TRÒN") ~= nil)

            -- thông tin nhân vật
            local data = LocalPlayer:FindFirstChild("Data")
            local function dv(n) local o = data and data:FindFirstChild(n) return o and o.Value or "?" end
            setv("me", string.format("Level %s  |  Beli %s  |  Fragments %s", tostring(dv("Level")), tostring(dv("Beli")), tostring(dv("Fragments"))), true)
        end

        local function scanHeavy()
            -- Đảo sự kiện
            local locs = workspace:FindFirstChild("_WorldOrigin") and workspace._WorldOrigin:FindFirstChild("Locations")
            local map = workspace:FindFirstChild("Map")
            local ev = {}
            for _, e in ipairs({
                {"Mirage Island", {"MysticIsland", "Mirage Island"}},
                {"Prehistoric Island", {"PrehistoricIsland", "Prehistoric Island"}},
                {"Kitsune Island", {"KitsuneIsland", "Kitsune Island"}},
                {"Frozen Dimension", {"FrozenDimension", "Frozen Dimension"}},
            }) do
                if findIn({locs, map, workspace}, e[2]) then ev[#ev + 1] = "✔ " .. e[1] end
            end
            setv("events", #ev > 0 and table.concat(ev, "   ") or "No event islands currently exist", #ev > 0)

            -- Trái trên đất (chỉ xét con trực tiếp của workspace cho nhẹ)
            local fr = {}
            for _, o in ipairs(workspace:GetChildren()) do
                if o:IsA("Tool") and string.find(o.Name, "Fruit", 1, true) then
                    fr[#fr + 1] = (o.Name:gsub("%s*Fruit%s*", ""))
                end
            end
            setv("fruits", #fr > 0 and (#fr .. " fruits: " .. table.concat(fr, ", ")) or "No fruits on the ground", #fr > 0)

            -- Boss xuất hiện trong workspace.Enemies
            local enemies = workspace:FindFirstChild("Enemies")
            local bs = {}
            if enemies then
                for _, b in ipairs(BOSS_LIST) do
                    for _, nm in ipairs(b[2]) do
                        local m = enemies:FindFirstChild(nm)
                        local h = m and m:FindFirstChildOfClass("Humanoid")
                        if m and h and h.Health > 0 then bs[#bs + 1] = b[1] break end
                    end
                end
            end
            setv("bosses", #bs > 0 and table.concat(bs, ", ") or "No bosses currently spawned", #bs > 0)

            -- Cake Prince
            if World3 then
                setv("cake", EH and EH.cakeLeft and ("Còn " .. tostring(EH.cakeLeft) .. " / 500 mobs") or "No data yet (open the Boss tab and wait a few seconds)", EH and EH.cakeLeft ~= nil)
            else
                setv("cake", "Only available in Sea 3", false)
            end
        end

        local function scanElite()
            if not World3 then setv("elite", "Only available in Sea 3", false) return end
            local commF = ReplicatedStorage:FindFirstChild("Remotes") and ReplicatedStorage.Remotes:FindFirstChild("CommF_")
            if not commF then setv("elite", "Unable to read data", false) return end
            local ok, r = pcall(function() return commF:InvokeServer("EliteHunter", "Progress") end)
            setv("elite", ok and ("Hunted: " .. tostring(r)) or "Unable to read data", ok)
        end

        _G.MHSpawn(function()
            local n = 0
            while task.wait(1) do
                if statusPage.Visible then          -- chỉ quét khi đang mở tab Status (đỡ lag)
                    pcall(scanLight)
                    if n % 3 == 0 then pcall(scanHeavy) end
                    if n % 15 == 0 then _G.MHSpawn(function() pcall(scanElite) end) end
                    n += 1
                else
                    n = 0
                end
            end
        end)

        -- Status là tab đầu tiên và mở sẵn
        local data = tabs["Status"]
        data.Button.LayoutOrder = -1
        for _, d in pairs(tabs) do
            d.Page.Visible = false
            d.Indicator.Visible = false
            d.Button.TextColor3 = Color3.fromRGB(165, 168, 180)
            d.Button.BackgroundTransparency = 1
        end
        data.Page.Visible = true
        data.Indicator.Visible = true
        data.Button.TextColor3 = Color3.fromRGB(255, 255, 255)
        data.Button.BackgroundTransparency = 0.9
        pageTitle.Text = "Status And Server"

        -- Thứ tự tab: Status, Shop, Config, Skills, Farm, Boss, Gacha
        -- Thứ tự danh mục theo ảnh Banana Cat Hub.
        for i, nm in ipairs({"Shop", "Status", "Config", "Skills", "Farm", "Boss", "Gacha"}) do
            if tabs[nm] then tabs[nm].Button.LayoutOrder = i end
        end

        -- Tiêu đề nhóm trong từng trang cho dễ nhìn
        function MH.section(page, text, order)
            if not page then return end
            local lbl = Instance.new("TextLabel")
            lbl.Name = "Section_" .. text
            lbl.Size = UDim2.new(1, 0, 0, 22)
            lbl.BackgroundTransparency = 1
            lbl.Text = text
            lbl.TextColor3 = Color3.fromRGB(255, 255, 255)
            lbl.TextSize = 13
            lbl.Font = Enum.Font.GothamBold
            lbl.TextXAlignment = Enum.TextXAlignment.Left
            lbl.LayoutOrder = order
            lbl.Parent = page
        end
        MH.section(farmPage, "Farm", 10)
        MH.section(farmPage, "Material", 20)
        MH.section(farmPage, "Other Farm", 30)
        MH.section(bossPage, "Boss", -1)
        MH.section(bossPage, "Elite", 4)
        MH.section(gachaPage, "Bones", 0)
        MH.section(gachaPage, "Fruit", 2)
        MH.section(shopPage, "Shop", 0)
        MH.section(settingsPage, "Weapon & Distance", 0)
        MH.section(settingsPage, "Fast Attack", 10)
        MH.section(settingsPage, "Haki & Race", 20)
        MH.section(settingsPage, "Misc", 30)
        MH.section(settingsPage, "Multi Stats", 40)
        -- MULTI-SELECT STATS: cho phép chọn nhiều nhóm chỉ số cùng lúc
        do
            local selectedStats = {Melee = true, Defense = false, Sword = false, Gun = false, ["Blox Fruit"] = false}
            local statNames = {"Melee", "Defense", "Sword", "Gun", "Blox Fruit"}
            local amount = 1
            local autoEnabled = false
            local running = false
            local order = 41
            local accent = BANANA_YELLOW or Color3.fromRGB(255, 190, 40)
            local panel = Instance.new("Frame")
            panel.Name = "MultiStatsPanel"
            panel.Size = UDim2.new(1, -4, 0, 172)
            panel.BackgroundColor3 = Color3.fromRGB(25, 27, 34)
            panel.BackgroundTransparency = 0.15
            panel.BorderSizePixel = 0
            panel.LayoutOrder = order
            panel.Parent = settingsPage
            addCorner(panel, 8)
            addStroke(panel, Color3.fromRGB(65, 68, 80), 1)

            local heading = Instance.new("TextLabel")
            heading.Size = UDim2.new(1, -16, 0, 22)
            heading.Position = UDim2.new(0, 8, 0, 5)
            heading.BackgroundTransparency = 1
            heading.Text = "Select multiple stats (click to toggle)"
            heading.TextColor3 = Color3.fromRGB(240, 240, 245)
            heading.TextSize = 11
            heading.Font = Enum.Font.GothamBold
            heading.TextXAlignment = Enum.TextXAlignment.Left
            heading.Parent = panel

            local buttons = {}
            for i, statName in ipairs(statNames) do
                local b = Instance.new("TextButton")
                b.Name = "Stat_" .. statName:gsub("%s", "")
                b.Size = UDim2.new(0.19, -3, 0, 28)
                b.Position = UDim2.new((i - 1) * 0.2, 8, 0, 32)
                b.BackgroundColor3 = Color3.fromRGB(38, 40, 49)
                b.BorderSizePixel = 0
                b.AutoButtonColor = true
                b.TextSize = 10
                b.Font = Enum.Font.GothamBold
                b.TextColor3 = Color3.fromRGB(205, 208, 218)
                b.Parent = panel
                addCorner(b, 5)
                buttons[statName] = b
                local function refreshButton()
                    b.Text = (selectedStats[statName] and "✓ " or "□ ") .. statName
                    b.BackgroundColor3 = selectedStats[statName] and Color3.fromRGB(55, 95, 55) or Color3.fromRGB(38, 40, 49)
                    b.TextColor3 = selectedStats[statName] and Color3.fromRGB(220, 255, 220) or Color3.fromRGB(205, 208, 218)
                end
                refreshButton()
                b.MouseButton1Click:Connect(function()
                    selectedStats[statName] = not selectedStats[statName]
                    refreshButton()
                end)
            end

            local amountLabel = Instance.new("TextLabel")
            amountLabel.Size = UDim2.new(0, 105, 0, 26)
            amountLabel.Position = UDim2.new(0, 8, 0, 68)
            amountLabel.BackgroundTransparency = 1
            amountLabel.Text = "Points per allocation:"
            amountLabel.TextColor3 = Color3.fromRGB(220, 220, 228)
            amountLabel.TextSize = 10
            amountLabel.Font = Enum.Font.GothamMedium
            amountLabel.TextXAlignment = Enum.TextXAlignment.Left
            amountLabel.Parent = panel

            local amountBox = Instance.new("TextBox")
            amountBox.Name = "StatsAmount"
            amountBox.Size = UDim2.new(0, 90, 0, 26)
            amountBox.Position = UDim2.new(0, 112, 0, 68)
            amountBox.BackgroundColor3 = Color3.fromRGB(15, 17, 22)
            amountBox.BorderSizePixel = 0
            amountBox.Text = "1"
            amountBox.PlaceholderText = "Enter point amount"
            amountBox.TextColor3 = Color3.fromRGB(255, 255, 255)
            amountBox.TextSize = 12
            amountBox.Font = Enum.Font.GothamBold
            amountBox.ClearTextOnFocus = false
            amountBox.Parent = panel
            addCorner(amountBox, 5)
            addStroke(amountBox, Color3.fromRGB(65, 68, 80), 1)
            amountBox.FocusLost:Connect(function()
                local n = tonumber(amountBox.Text)
                amount = math.clamp(math.floor(n or 1), 1, 10000)
                amountBox.Text = tostring(amount)
            end)

            local function selectedCount()
                local n = 0
                for _, statName in ipairs(statNames) do if selectedStats[statName] then n += 1 end end
                return n
            end
            local status = Instance.new("TextLabel")
            status.Size = UDim2.new(1, -16, 0, 18)
            status.Position = UDim2.new(0, 8, 0, 98)
            status.BackgroundTransparency = 1
            status.Text = "Status: Ready"
            status.TextColor3 = Color3.fromRGB(150, 220, 150)
            status.TextSize = 10
            status.Font = Enum.Font.Gotham
            status.TextXAlignment = Enum.TextXAlignment.Left
            status.Parent = panel

            local function getAvailableStatPoints()
                local data = LocalPlayer:FindFirstChild("Data")
                local points = data and (data:FindFirstChild("Points") or data:FindFirstChild("StatPoints"))
                return points and math.max(0, tonumber(points.Value) or 0) or nil
            end

            local function addSelectedPoints()
                if selectedCount() == 0 then status.Text = "Status: Select at least one stat" return false end
                local remotes = ReplicatedStorage:FindFirstChild("Remotes")
                local commF = remotes and remotes:FindFirstChild("CommF_")
                if not commF then status.Text = "Status: CommF_ not found" return false end

                local available = getAvailableStatPoints()
                if available == 0 then
                    status.Text = "Status: Not enough stat points — waiting for points"
                    status.TextColor3 = Color3.fromRGB(240, 170, 100)
                    return false
                end

                local done, spent = 0, 0
                for _, statName in ipairs(statNames) do
                    if selectedStats[statName] then
                        available = getAvailableStatPoints()
                        if available ~= nil and available <= 0 then break end
                        local amountNow = available and math.min(amount, available) or amount
                        local remoteStat = statName == "Blox Fruit" and "Demon Fruit" or statName
                        local ok, result = pcall(function()
                            return commF:InvokeServer("AddPoint", remoteStat, amountNow)
                        end)
                        task.wait(0.15)
                        local after = getAvailableStatPoints()
                        if after ~= nil and available ~= nil then
                            local delta = math.max(0, available - after)
                            if delta > 0 then
                                done += 1
                                spent += delta
                            elseif after <= 0 then
                                break
                            end
                        elseif ok and result ~= false then
                            done += 1
                            spent += amountNow
                        end
                    end
                end

                local left = getAvailableStatPoints()
                if left == 0 then
                    status.Text = "Status: No stat points left — Auto Stats will wait"
                    status.TextColor3 = Color3.fromRGB(240, 170, 100)
                elseif spent > 0 then
                    status.Text = "Status: Added " .. spent .. " points; remaining " .. tostring(left or "?")
                    status.TextColor3 = Color3.fromRGB(150, 220, 150)
                else
                    status.Text = "Status: No points added; check available stat points"
                    status.TextColor3 = Color3.fromRGB(240, 170, 100)
                end
                return spent > 0
            end

            local addBtn = Instance.new("TextButton")
            addBtn.Name = "AddSelectedStats"
            addBtn.Size = UDim2.new(0.56, -10, 0, 27)
            addBtn.Position = UDim2.new(0, 8, 0, 125)
            addBtn.BackgroundColor3 = Color3.fromRGB(45, 110, 65)
            addBtn.BorderSizePixel = 0
            addBtn.Text = "ADD SELECTED STATS"
            addBtn.TextColor3 = Color3.new(1, 1, 1)
            addBtn.TextSize = 10
            addBtn.Font = Enum.Font.GothamBold
            addBtn.Parent = panel
            addCorner(addBtn, 5)
            addBtn.MouseButton1Click:Connect(addSelectedPoints)

            local autoBtn = Instance.new("TextButton")
            autoBtn.Name = "AutoMultiStats"
            autoBtn.Size = UDim2.new(0.44, -8, 0, 27)
            autoBtn.Position = UDim2.new(0.56, 4, 0, 125)
            autoBtn.BackgroundColor3 = Color3.fromRGB(48, 50, 60)
            autoBtn.BorderSizePixel = 0
            autoBtn.Text = "Auto Stats: OFF"
            autoBtn.TextColor3 = Color3.fromRGB(235, 235, 240)
            autoBtn.TextSize = 10
            autoBtn.Font = Enum.Font.GothamBold
            autoBtn.Parent = panel
            addCorner(autoBtn, 5)
            autoBtn.MouseButton1Click:Connect(function()
                autoEnabled = not autoEnabled
                autoBtn.Text = autoEnabled and "Auto Stats: ON" or "Auto Stats: OFF"
                autoBtn.BackgroundColor3 = autoEnabled and Color3.fromRGB(45, 110, 65) or Color3.fromRGB(48, 50, 60)
                if autoEnabled and not running then
                    running = true
                    _G.MHSpawn(function()
                        while autoEnabled do
                            local ok, added = pcall(addSelectedPoints)
                            -- Khi hết điểm thì không spam AddPoint; tự kiểm tra lại thưa hơn.
                            if not ok or added == false then
                                task.wait(3)
                            else
                                task.wait(0.8)
                            end
                        end
                        running = false
                    end)
                end
            end)
        end

        MH.section(settingsPage, "Redeem Code", 50)
    end)
    if not okSt then warn("[Status] Lỗi tạo tab Status:", errSt) end
end

-- Đã gỡ toàn bộ TAB Server Hop theo yêu cầu.

-- =========================================================
-- SHOP: MUA FIGHTING STYLE (MELEE) + BAY TỚI NPC
-- Tích hợp vào menu Shop hiện tại; chỉ chạy một kiểu võ tại một thời điểm.
-- Dùng _G.FlyStraight sẵn có để không tạo thêm hệ thống điều khiển bay chồng nhau.
-- =========================================================
_G.MHSpawn(function()
    local okInit, initErr = pcall(function()
    local STYLE_NPCS = {
        {id = "BuyBlackLegToggle", title = "Mua Black Leg", style = "BlackLeg", remote = "BuyBlackLeg", pos = {
            [1] = Vector3.new(-993.29, 27.30, 4024.69),
            [2] = Vector3.new(-4750.61, 35.08, -4846.33),
            [3] = Vector3.new(-5043.64, 371.35, -3183.40),
        }},
        {id = "BuyElectroToggle", title = "Mua Electro", style = "Electro", remote = "BuyElectro", pos = {
            [1] = Vector3.new(-4635.59, 13.46, -354.97),
            [2] = Vector3.new(-4863.81, 35.08, -4767.54),
            [3] = Vector3.new(-4993.20, 314.56, -3198.06),
        }},
        {id = "BuyFishmanKarateToggle", title = "Mua Fishman Karate", style = "FishmanKarate", remote = "BuyFishmanKarate", pos = {
            [1] = Vector3.new(61714.93, 52.18, 874.00),
            [2] = Vector3.new(-4960.04, 35.08, -4662.67),
            [3] = Vector3.new(-5017.39, 371.35, -3187.53),
        }},
        {id = "BuySuperhumanToggle", title = "Mua Superhuman", style = "Superhuman", remote = "BuySuperhuman", pos = {
            [2] = Vector3.new(1378.05, 247.43, -5189.37),
            [3] = Vector3.new(-4997.53, 371.35, -3197.46),
        }},
        {id = "BuyDeathStepToggle", title = "Mua Death Step", style = "DeathStep", remote = "BuyDeathStep", pos = {
            [2] = Vector3.new(6360.04, 296.67, -6763.93),
            [3] = Vector3.new(-4997.64, 314.56, -3220.37),
        }},
        {id = "BuySharkmanKarateToggle", title = "Mua Sharkman Karate", style = "SharkmanKarate", remote = "BuySharkmanKarate", pos = {
            [2] = Vector3.new(-2602.40, 239.22, -10314.75),
            [3] = Vector3.new(-4970.48, 314.56, -3225.04),
        }},
        {id = "BuyElectricClawToggle", title = "Mua Electric Claw", style = "ElectricClaw", remote = "BuyElectricClaw", pos = {
            [3] = Vector3.new(-10369.83, 331.69, -10126.49),
        }},
        {id = "BuyDragonTalonToggle", title = "Mua Dragon Talon", style = "DragonTalon", remote = "BuyDragonTalon", pos = {
            [3] = Vector3.new(5662.03, 1211.32, 858.60),
        }},
        {id = "BuyGodHumanToggle", title = "Mua Godhuman", style = "GodHuman", remote = "BuyGodhuman", pos = {
            [3] = Vector3.new(-13775.56, 334.66, -9877.67),
        }},
        {id = "BuySanguineArtToggle", title = "Mua Sanguine Art", style = "SanguineArt", remote = "BuySanguineArt", pos = {
            [3] = Vector3.new(-16514.86, 23.18, -190.84),
        }},
    }

    Q.MeleeShop = {running = false, token = 0, activeStyle = nil, status = "Sẵn sàng"}

    local statusCard = Instance.new("Frame")
    statusCard.Name = "MeleeShopStatus"
    statusCard.Size = UDim2.new(1, 0, 0, 50)
    statusCard.BackgroundColor3 = BANANA_CARD
    statusCard.LayoutOrder = 2
    statusCard.Parent = shopPage
    addCorner(statusCard, 8)
    addStroke(statusCard, BANANA_CARD_BORDER, 1.2)

    local statusTitle = Instance.new("TextLabel")
    statusTitle.Size = UDim2.new(1, -20, 0, 19)
    statusTitle.Position = UDim2.new(0, 10, 0, 3)
    statusTitle.BackgroundTransparency = 1
    statusTitle.Text = "🥋 MELEE FIGHTING STYLE SHOP"
    statusTitle.TextColor3 = BANANA_YELLOW
    statusTitle.TextSize = 11
    statusTitle.Font = Enum.Font.GothamBold
    statusTitle.TextXAlignment = Enum.TextXAlignment.Left
    statusTitle.Parent = statusCard

    local statusText = Instance.new("TextLabel")
    statusText.Size = UDim2.new(1, -20, 0, 23)
    statusText.Position = UDim2.new(0, 10, 0, 23)
    statusText.BackgroundTransparency = 1
    statusText.Text = "Status: Ready"
    statusText.TextColor3 = Color3.fromRGB(205, 205, 212)
    statusText.TextSize = 10
    statusText.Font = Enum.Font.Gotham
    statusText.TextXAlignment = Enum.TextXAlignment.Left
    statusText.TextWrapped = true
    statusText.Parent = statusCard

    local function setStatus(message)
        Q.MeleeShop.status = tostring(message)
        if statusText and statusText.Parent then
            statusText.Text = "Status: " .. Q.MeleeShop.status
        end
    end

    local function currentSea()
        if placeId == 2753915549 or placeId == 85211729168715 then return 1 end
        if placeId == 4442272183 or placeId == 79091703265657 then return 2 end
        if placeId == 7449423635 or placeId == 100117331123089 then return 3 end
        if World1 then return 1 end
        if World2 then return 2 end
        if World3 then return 3 end
        return currentSeaIndex
    end

    local function getRoot()
        local character = LocalPlayer.Character
        return character and character:FindFirstChild("HumanoidRootPart")
    end

    local function setOtherStyleTogglesOff(exceptId)
        for _, entry in ipairs(STYLE_NPCS) do
            if entry.id ~= exceptId and toggleUpdateFuncs[entry.id] then
                pcall(toggleUpdateFuncs[entry.id], false)
            end
        end
    end

    local function pauseTravelModes()
        -- Không bắt đầu giữa lúc một hệ thống khác đang ở giữa thao tác di chuyển.
        if _G.FruitPickupBusy or _G.PirateRaidBusy or _G.EliteBusy then
            return nil, "Fruit collection/Boss activity is in progress. Wait for it to finish and try again."
        end
        if Q.DK and Q.DK.on then
            return nil, "Disable Auto Dough King before traveling to purchase a fighting style."
        end

        local saved = {
            farm = autoFarmEnabled,
            material = autoFarmMaterialEnabled,
            chest = autoChestEnabled,
            pickup = _G.AutoPickupFruit,
            pirateRaid = _G.PirateRaidFarm,
            elite = _G.EliteHunter,
            tyrantFarm = _G.TyrantFarm,
            tyrantSummon = _G.TyrantSummon,
            randomFruit = autoRandomFruitEnabled,
            unlockSea = _G.AutoUnlockSea,
        }

        _G.AutoUnlockSea = false
        autoFarmEnabled = false
        autoFarmMaterialEnabled = false
        autoChestEnabled = false
        _G.AutoPickupFruit = false
        _G.PirateRaidFarm = false
        _G.EliteHunter = false
        _G.TyrantFarm = false
        _G.TyrantSummon = false
        autoRandomFruitEnabled = false

        for _, id in ipairs({"AutoFarmTargetToggle", "AutoFarmMaterialToggle", "AutoFarmChestToggle", "AutoPickupFruitToggle", "AutoRandomFruitToggle", "AutoEliteHunterToggle", "AutoTyrantFarmToggle", "AutoTyrantSummonToggle"}) do
            if toggleUpdateFuncs[id] then pcall(toggleUpdateFuncs[id], false) end
        end
        stopAllFlying()
        return saved
    end

    local function resumeTravelModes(saved)
        if not saved then return end
        autoFarmEnabled = saved.farm
        autoFarmMaterialEnabled = saved.material
        autoChestEnabled = saved.chest
        _G.AutoPickupFruit = saved.pickup
        _G.PirateRaidFarm = saved.pirateRaid
        _G.EliteHunter = saved.elite
        _G.TyrantFarm = saved.tyrantFarm
        _G.TyrantSummon = saved.tyrantSummon
        autoRandomFruitEnabled = saved.randomFruit
        _G.AutoUnlockSea = saved.unlockSea

        local toggles = {
            {"AutoFarmTargetToggle", saved.farm},
            {"AutoFarmMaterialToggle", saved.material},
            {"AutoFarmChestToggle", saved.chest},
            {"AutoPickupFruitToggle", saved.pickup},
            {"AutoRandomFruitToggle", saved.randomFruit},
            {"AutoEliteHunterToggle", saved.elite},
            {"AutoTyrantFarmToggle", saved.tyrantFarm},
            {"AutoTyrantSummonToggle", saved.tyrantSummon},
        }
        for _, row in ipairs(toggles) do
            if toggleUpdateFuncs[row[1]] then pcall(toggleUpdateFuncs[row[1]], row[2] == true) end
        end
    end

    local function runPurchase(entry, token, sea, npcPos, saved)
        local successMessage = nil
        local failureMessage = nil
        -- Tất cả luồng mua võ đều BAY THẬT bằng TweenService ở tốc độ 190.
        -- Không dùng CFrame để nhảy thẳng tới NPC hoặc cổng.
        -- Sea 3: cho phép router portal (Castle / Floating Turtle / Hydra) nếu đã mở cổng.
        _G.MeleeInstantTravel = false
        _G.__MHThirdSeaPortalBypass = false

        local ok, err = pcall(function()
            -- Sea 1: các võ khác đều bán ở ngoài; đang ở đảo dưới nước thì bay ra qua xoáy nước trước.
            if sea == 1 and entry.style ~= "FishmanKarate" then
                local r0 = getRoot()
                if r0 and Q.inUnderwaterCity(r0) then
                    setStatus("Sea 1 — đang ở đảo dưới nước, bay ra qua xoáy nước trước...")
                    local exitDeadline = os.clock() + 90
                    while os.clock() < exitDeadline do
                        if not (Q.MeleeShop.running and Q.MeleeShop.token == token and _G.BuyMeleeActive == true) then
                            failureMessage = "Fighting-style purchase canceled."
                            return
                        end
                        local r = getRoot()
                        if not r or not Q.inUnderwaterCity(r) then break end
                        if not Q.leaveUnderwaterCity(r) then break end
                        task.wait(0.25)
                    end
                    local r1 = getRoot()
                    if r1 and Q.inUnderwaterCity(r1) then
                        error("Chưa ra khỏi đảo dưới nước được; thử lại khi nhân vật đứng ổn định.")
                    end
                end
            end

            -- Fishman Karate ở Sea 1 nằm trong Underwater City.
            -- Không bay thẳng tới tọa độ X > 50000 từ ngoài biển: phải qua whirlpool/requestEntrance trước.
            if entry.style == "FishmanKarate" and sea == 1 then
                local transitDeadline = os.clock() + 75
                Q.gateArriveAt = nil
                Q.flyingToGate = false
                setStatus("Sea 1 — đang bay tới cổng xoáy Underwater City (tốc độ 190)...")

                while os.clock() < transitDeadline do
                    if not (Q.MeleeShop.running and Q.MeleeShop.token == token and _G.BuyMeleeActive == true) then
                        failureMessage = "Fishman Karate purchase canceled."
                        return
                    end

                    local root = getRoot()
                    if root and root.Position.X >= 50000 then
                        -- Đã chuyển đến vùng Underwater City; tiếp tục bay tới NPC dạy võ.
                        break
                    end

                    if root then
                        local enterOk, enterResult = pcall(function()
                            return Q.enterIfNeeded(root, npcPos, "melee-shop")
                        end)
                        if not enterOk then
                            error("Lỗi khi đi qua cổng vào Underwater City: " .. tostring(enterResult))
                        end
                    end
                    task.wait(0.25)
                end

                local root = getRoot()
                if not root or root.Position.X < 50000 then
                    error("Chưa vào được Underwater City sau 75 giây. Hãy kiểm tra cổng xoáy Sea 1 và thử lại.")
                end
                setStatus("Đã vào Underwater City — đang bay tới NPC Fishman Karate (tốc độ 190)...")
            end

            -- Sea 2: nếu đang ở trong Thuyền Ma nhưng NPC mua võ nằm ngoài,
            -- phải thoát qua cửa bên trong (922.90, 128.40, 32841.96) trước khi bay tới NPC.
            -- Vòng lặp chờ bộ điều phối xác nhận đã sang đúng phía, tránh tween thẳng qua khoảng cách lớn.
            if World2 then
                local transitDeadline = os.clock() + 75
                local function inCursedShip(pos)
                    return Q.isCursedShipPosition(pos)
                end
                while os.clock() < transitDeadline do
                    if not (Q.MeleeShop.running and Q.MeleeShop.token == token and _G.BuyMeleeActive == true) then
                        failureMessage = "Fighting-style purchase canceled."
                        return
                    end

                    local root = getRoot()
                    if not root then
                        task.wait(0.25)
                    else
                        local playerInShip = inCursedShip(root.Position)
                        local npcInShip = inCursedShip(npcPos)
                        if playerInShip == npcInShip then break end

                        local transitOk, transitErr = pcall(function()
                            return Q.enterIfNeeded(root, npcPos, "melee-shop")
                        end)
                        if not transitOk then
                            error("Lỗi khi thoát Thuyền Ma trước khi mua võ: " .. tostring(transitErr))
                        end
                        task.wait(0.25)
                    end
                end

                local root = getRoot()
                if not root or inCursedShip(root.Position) ~= inCursedShip(npcPos) then
                    error("Chưa thoát/đi qua cổng Thuyền Ma thành công trong 75 giây; chưa thể bay tới NPC mua võ.")
                end
            end

            -- Sea 3: nếu đang ở Pháo đài / Đảo phụ nữ (Hydra) mà NPC ở Đảo rùa (Floating Turtle)
            -- (Electric Claw, Godhuman...), ưu tiên đi cổng di chuyển khi đã mở.
            if sea == 3 and Q.ThirdSeaPortals and not _G.__MHThirdSeaPortalBypass then
                local root0 = getRoot()
                if root0 then
                    local fromIsland = Q.ThirdSeaPortals.classifyNear(root0.Position)
                    local targetIsland = Q.ThirdSeaPortals.classify(npcPos)
                    if fromIsland and targetIsland and fromIsland ~= targetIsland then
                        setStatus("Sea 3 — " .. tostring(fromIsland) .. " → " .. tostring(targetIsland) .. " (portal nếu đã mở)...")
                        local meleeActive = function()
                            return Q.MeleeShop.running and Q.MeleeShop.token == token and _G.BuyMeleeActive == true
                        end
                        local okPlan, plan = pcall(function()
                            return Q.ThirdSeaPortals.makePlan(root0.Position, npcPos)
                        end)
                        if not (okPlan and plan) then
                            -- Không xác minh được portal trên map: thử đường dự phòng (requestEntrance) trước khi bay thường.
                            local okFb, fbOk = pcall(Q.ThirdSeaPortals.remoteFallback, fromIsland, targetIsland, 190, meleeActive)
                            if not meleeActive() then
                                failureMessage = "Fighting-style purchase canceled."
                                return
                            end
                            if okFb and fbOk then
                                setStatus("Sea 3 — đã qua cổng tới " .. tostring(targetIsland))
                            end
                        end
                        if okPlan and plan then
                            local okRoute, reached = pcall(function()
                                return Q.ThirdSeaPortals.execute(root0, CFrame.new(npcPos + Vector3.new(0, 3, 0)), 190, function()
                                    return Q.MeleeShop.running and Q.MeleeShop.token == token and _G.BuyMeleeActive == true
                                end, plan)
                            end)
                            if okRoute and reached == true then
                                -- đã tới vùng đích qua portal; tiếp tục căn sát NPC bên dưới
                            elseif not (Q.MeleeShop.running and Q.MeleeShop.token == token and _G.BuyMeleeActive == true) then
                                failureMessage = "Fighting-style purchase canceled."
                                return
                            else
                                -- Đã thử cổng trên map nhưng chưa tới đảo đích: thử đường dự phòng.
                                local rNow = getRoot()
                                local nowIsl = rNow and Q.ThirdSeaPortals.classifyNear(rNow.Position)
                                if nowIsl and nowIsl ~= targetIsland then
                                    pcall(Q.ThirdSeaPortals.remoteFallback, nowIsl, targetIsland, 190, meleeActive)
                                end
                            end
                        else
                            setStatus("Sea 3 — chưa mở/không thấy cổng; bay đường thường tới NPC " .. entry.style)
                        end
                    end
                end
            end

            setStatus("Sea " .. sea .. " — đang bay tới NPC " .. entry.style .. " (tốc độ 190)...")
            local destination = npcPos + Vector3.new(0, 3, 0)
            local arrived = false
            if Q.MeleeShop.running and Q.MeleeShop.token == token and _G.BuyMeleeActive == true then
                local root = getRoot()
                if root then
                    local distance = (root.Position - destination).Magnitude
                    if distance <= 3 then
                        arrived = true
                    else
                        -- Bay vật lý bằng TweenService: không gán CFrame để dịch chuyển.
                        -- Thời lượng = khoảng cách / 190 studs mỗi giây.
                        if currentFlyTween then
                            pcall(function() currentFlyTween:Cancel() end)
                            currentFlyTween = nil
                        end
                        if currentMoveTween then
                            pcall(function() currentMoveTween:Cancel() end)
                            currentMoveTween = nil
                        end

                        local duration = math.max(distance / 190, 0.05)
                        -- Portal route có thể 2 chặng: cho thêm thời gian chờ
                        local waitExtra = 3
                        if Q.ThirdSeaPortals then
                            local fi = Q.ThirdSeaPortals.classify(root.Position)
                            local ti = Q.ThirdSeaPortals.classify(destination)
                            if fi and ti and fi ~= ti then waitExtra = 35 end
                        end
                        local tween = TweenService:Create(
                            root,
                            TweenInfo.new(duration, Enum.EasingStyle.Linear),
                            {CFrame = CFrame.new(destination)}
                        )
                        currentMoveTween = tween
                        tween:Play()
                        local deadline = os.clock() + duration + waitExtra

                        while tween.PlaybackState == Enum.PlaybackState.Playing and os.clock() < deadline do
                            if not (Q.MeleeShop.running and Q.MeleeShop.token == token and _G.BuyMeleeActive == true) then
                                pcall(function() tween:Cancel() end)
                                if currentMoveTween == tween then currentMoveTween = nil end
                                failureMessage = "Đã hủy thao tác bay tới NPC."
                                return
                            end
                            task.wait()
                        end

                        if currentMoveTween == tween then currentMoveTween = nil end
                        if tween.PlaybackState == Enum.PlaybackState.Playing then
                            pcall(function() tween:Cancel() end)
                        end
                        task.wait(0.1)
                        root = getRoot()
                        arrived = root ~= nil and (root.Position - destination).Magnitude <= 12
                    end
                end
            end

            if not (Q.MeleeShop.running and Q.MeleeShop.token == token and _G.BuyMeleeActive == true) then
                failureMessage = "Fighting-style purchase canceled."
                return
            end
            if not arrived then
                error("Không tới được NPC trong thời gian cho phép; thử lại khi nhân vật đã hồi sinh/đứng ổn định.")
            end

            local hrp = getRoot()
            if not hrp or (hrp.Position - npcPos).Magnitude > 12 then
                error("Not close enough to the NPC to send the purchase request.")
            end

            local commF = getCommF()
            if not commF then error("ReplicatedStorage.Remotes.CommF_ not found.") end

            setStatus("Reached the NPC — sending purchase request for " .. entry.style .. "...")
            local finished, callOk, callResult = false, false, nil
            _G.MHSpawn(function()
                callOk, callResult = pcall(function()
                    return commF:InvokeServer(entry.remote)
                end)
                finished = true
            end)

            local deadline = os.clock() + 8
            while not finished and os.clock() < deadline do
                if not (Q.MeleeShop.running and Q.MeleeShop.token == token and _G.BuyMeleeActive == true) then
                    failureMessage = "Fighting-style purchase canceled."
                    return
                end
                task.wait(0.1)
            end

            if not finished then
                error("The server did not respond to the purchase request after 8 seconds. Check Beli/Fragments and fighting-style unlock requirements.")
            end
            if not callOk then error("Purchase request failed: " .. tostring(callResult)) end

            successMessage = "Đã bay tới NPC và gửi lệnh " .. entry.remote .. "; check the Fighting Styles list in-game."
            if callResult ~= nil then
                successMessage = successMessage .. " Response: " .. tostring(callResult):sub(1, 70)
            end
        end)

        if not ok then failureMessage = tostring(err) end

        -- Chỉ tác vụ hiện hành được dọn trạng thái, tránh đè lên một tác vụ mới.
        if Q.MeleeShop.token == token then
            _G.BuyMeleeActive = false
            _G.MeleeInstantTravel = false
            Q.gateArriveAt = nil
            Q.MeleeShop.running = false
            Q.MeleeShop.activeStyle = nil
            stopAllFlying()
            resumeTravelModes(saved)
            for _, item in ipairs(STYLE_NPCS) do
                if toggleUpdateFuncs[item.id] then pcall(toggleUpdateFuncs[item.id], false) end
            end
            if successMessage then
                setStatus(successMessage)
            elseif failureMessage then
                setStatus(failureMessage)
            else
                setStatus("Finished.")
            end
        else
            -- Nếu token đổi do người dùng bấm tắt, job cũ vẫn phải khôi phục Auto Farm.
            _G.BuyMeleeActive = false
            _G.MeleeInstantTravel = false
            Q.gateArriveAt = nil
            Q.MeleeShop.running = false
            Q.MeleeShop.activeStyle = nil
            stopAllFlying()
            resumeTravelModes(saved)
            for _, item in ipairs(STYLE_NPCS) do
                if toggleUpdateFuncs[item.id] then pcall(toggleUpdateFuncs[item.id], false) end
            end
            setStatus(failureMessage or "Fighting-style purchase canceled.")
        end
    end

    for index, entry in ipairs(STYLE_NPCS) do
        createToggleFeature(shopPage, entry.id, entry.title,
            "Travel to the NPC in the current Sea and send the purchase request for " .. entry.style .. ". Enough money and unlock requirements are needed.",
            index + 2, false, function(enabled)
                if not enabled then
                    if Q.MeleeShop.running and Q.MeleeShop.activeStyle == entry.style then
                        Q.MeleeShop.token = Q.MeleeShop.token + 1
                        _G.BuyMeleeActive = false
                        setStatus("Canceling " .. entry.style .. "...")
                    end
                    return
                end

                if Q.MeleeShop.running then
                    if toggleUpdateFuncs[entry.id] then pcall(toggleUpdateFuncs[entry.id], false) end
                    setStatus("Running " .. tostring(Q.MeleeShop.activeStyle) .. "; turn off the active toggle to cancel it first.")
                    return
                end

                local sea = currentSea()
                local npcPos = entry.pos[sea]
                if not npcPos then
                    if toggleUpdateFuncs[entry.id] then pcall(toggleUpdateFuncs[entry.id], false) end
                    setStatus(entry.style .. " không có NPC được cấu hình ở Sea " .. tostring(sea) .. ".")
                    return
                end

                local saved, pauseError = pauseTravelModes()
                if not saved then
                    if toggleUpdateFuncs[entry.id] then pcall(toggleUpdateFuncs[entry.id], false) end
                    setStatus(pauseError or "Unable to start moving right now.")
                    return
                end

                Q.MeleeShop.token = Q.MeleeShop.token + 1
                local token = Q.MeleeShop.token
                Q.MeleeShop.running = true
                Q.MeleeShop.activeStyle = entry.style
                _G.BuyMeleeActive = true
                setOtherStyleTogglesOff(entry.id)
                setStatus("Enabled " .. entry.style .. " — preparing to fly to the NPC...")
                _G.MHSpawn(function()
                    runPurchase(entry, token, sea, npcPos, saved)
                end)
            end)
    end

    _G.CancelMeleePurchase = function()
        if not Q.MeleeShop.running then
            setStatus("No fighting-style purchase is currently running.")
            return
        end
        Q.MeleeShop.token = Q.MeleeShop.token + 1
        _G.BuyMeleeActive = false
        setStatus("Canceling fighting-style purchase...")
    end
    end)
    if not okInit then
        warn("[MeleeShop] Không khởi tạo được giao diện mua võ:", initErr)
    end
end)


-- MENU SAFETY: đảm bảo ScreenGui không bị tắt/ẩn sau khi thêm module Shop.
task.defer(function()
    pcall(function()
        if screenGui then
            local pg = LocalPlayer:FindFirstChild("PlayerGui")
            if not screenGui.Parent and pg then
                screenGui.Parent = pg
            end
            screenGui.Enabled = true  -- bảo đảm menu được hiển thị sau khi toàn bộ script đã chạy đến cuối
        end
        if mainFrame and not _G.MinhHubUserHidden then mainFrame.Visible = true end
        if toggleBtn then toggleBtn.Visible = true end
    end)
end)

-- Báo script đã chạy xong
-- =========================================================
-- GUN FAST ATTACK v2 (gộp vào file)
-- Bọc trong hàm riêng để không tăng số local cấp cao nhất của file.
-- Ghi đè FA.installGunAim / FA.gunM1 / FA.gunClick ở trên.
-- =========================================================
;(function()
    local GUN = FA.Gun or {}
    FA.Gun = GUN
    GUN.range       = 170    -- studs: chỉ bắn mục tiêu trong tầm này
    GUN.interval    = 0.12   -- giây giữa 2 phát (dự phòng)
    GUN.bulletSpeed = 350    -- studs/giây, dùng để bù chuyển động của quái
    GUN.lead        = true   -- bắn trước vị trí quái đang chạy
    GUN.lastShot    = 0
    GUN.busy        = false
    GUN.status      = "Chưa bắn"
    GUN.maxChecks   = 4      -- số mục tiêu tối đa kiểm tra tầm bắn/vật cản mỗi lần (giảm raycast)

    local rayParams = RaycastParams.new()
    rayParams.FilterType = Enum.RaycastFilterType.Exclude

    -- Hook cũ không còn dùng; giữ hàm để không lỗi nếu nơi khác còn gọi
    function FA.installGunAim() return false end

    local function aimPoint(mob, root, origin)
        local head = mob:FindFirstChild("Head")
        local aim = (head and head:IsA("BasePart") and head.Position) or (root.Position + Vector3.new(0, 1, 0))
        if GUN.lead then
            local dist = (aim - origin).Magnitude
            local vel = root.AssemblyLinearVelocity
            aim = aim + Vector3.new(vel.X, 0, vel.Z) * math.clamp(dist / GUN.bulletSpeed, 0, 0.5)
        end
        return aim
    end

    local function clearShot(cam, aim, char, mob)
        local origin = cam.CFrame.Position
        rayParams.FilterDescendantsInstances = {char}
        local hit = workspace:Raycast(origin, aim - origin, rayParams)
        if not hit then return true end
        if mob and hit.Instance:IsDescendantOf(mob) then return true end
        local enemies = workspace:FindFirstChild("Enemies")
        if enemies and hit.Instance:IsDescendantOf(enemies) then return true end
        return (hit.Position - aim).Magnitude < 5
    end

    local function pickTarget(cam, origin, char, targets)
        local cands, seen = {}, {}
        local function add(model, root)
            if not (model and root and root.Parent) or seen[model] then return end
            local hum = model:FindFirstChildOfClass("Humanoid")
            if not hum or hum.Health <= 0 then return end
            local d = (root.Position - origin).Magnitude
            if d > GUN.range then return end
            seen[model] = true
            local key = d
            if model == targetEnemy then key = key - 15 end   -- ưu tiên mục tiêu chính
            cands[#cands + 1] = {model = model, root = root, key = key}
        end
        for _, t in ipairs(targets or {}) do add(t.model, t.hrp) end
        if typeof(targetEnemy) == "Instance" and targetEnemy.Parent then
            add(targetEnemy, targetEnemy:FindFirstChild("HumanoidRootPart"))
        end
        if #cands == 0 then
            for _, e in ipairs(FA.snapshot()) do add(e.model, e.hrp) end
        end
        table.sort(cands, function(a, b) return a.key < b.key end)

        -- Chỉ kiểm tra tối đa GUN.maxChecks mục tiêu gần nhất (mỗi lần kiểm tra có raycast + chiếu màn hình)
        for i = 1, math.min(#cands, GUN.maxChecks) do
            local c = cands[i]
            local aim = aimPoint(c.model, c.root, origin)
            local v, on = cam:WorldToViewportPoint(aim)
            if on and v.Z > 0 and clearShot(cam, aim, char, c.model) then
                return c.model, aim
            end
        end
        return nil
    end

    -- Di chuột ảo tới đầu quái, click, rồi trả chuột về chỗ cũ (không xoay camera)
    local function shoot(tool, aim)
        local cam = workspace.CurrentCamera
        if not cam then return false end

        if okVIM and VirtualInputManager then
            local v = cam:WorldToViewportPoint(aim)
            local inset = 0
            pcall(function() inset = game:GetService("GuiService"):GetGuiInset().Y end)
            local x, y = v.X, v.Y + inset
            local back
            pcall(function() back = UserInputService:GetMouseLocation() end)

            pcall(function()
                VirtualInputManager:SendMouseMoveEvent(x, y, game)
                task.wait(0.03)   -- chờ Mouse.Hit cập nhật theo vị trí mới
                VirtualInputManager:SendMouseButtonEvent(x, y, 0, true, game, 0)
                task.wait(0.02)
                VirtualInputManager:SendMouseButtonEvent(x, y, 0, false, game, 0)
                task.wait(0.02)
                if back then VirtualInputManager:SendMouseMoveEvent(back.X, back.Y, game) end
            end)
            return true
        end

        -- Executor không có VirtualInputManager: chỉ kích hoạt súng
        return pcall(function() tool:Activate() end)
    end

    function FA.gunM1(tool, hrp, targets)
        if not tool or not FA.isGunTool(tool) then return false end
        if FA.gunClickEnabled == false then return false end

        local char = LocalPlayer.Character
        local root = hrp or (char and char:FindFirstChild("HumanoidRootPart"))
        local cam = workspace.CurrentCamera
        if not root or not cam then return false end

        local now = os.clock()
        local interval = math.max(0.06, tonumber(FA.gunClickInterval) or GUN.interval)
        -- Đang trong nhịp chờ: coi như đã bắn để vòng Fast Attack không báo lỗi
        if GUN.busy or now - GUN.lastShot < interval then return true end

        if FA.userOverHub() then
            GUN.status = "Chuột đang ở menu - tạm ngừng bắn"
            FA.gunLast = GUN.status
            return false
        end

        local mob, aim = pickTarget(cam, root.Position, char, targets)
        if not mob then
            GUN.status = "Không có mục tiêu trong tầm / tầm nhìn"
            FA.gunLast = GUN.status
            return false
        end

        GUN.lastShot = now
        GUN.busy = true
        GUN.status = "Bắn " .. mob.Name
        FA.gunLast = GUN.status
        task.spawn(function()
            pcall(shoot, tool, aim)
            GUN.busy = false
        end)
        return true
    end

    function FA.gunClick(tool, targets)
        return FA.gunM1(tool, nil, targets)
    end
end)()

-- =========================================================
-- AUTO LEVEL THÔNG MINH v2 (gộp vào file)
--  * Chấm điểm: gần + máu thấp + đúng quest, giữ mục tiêu hiện tại
--  * Phát hiện kẹt: đứng sát mà máu không giảm quá lâu -> cấm tạm
--  * Bỏ qua quái ở xa khu quest (đảo khác)
-- =========================================================
Q.LF = Q.LF or {
    sticky = nil,
    blacklist = setmetatable({}, {__mode = "k"}),   -- [model] = thời điểm hết cấm
    hpRec = setmetatable({}, {__mode = "k"}),       -- [model] = {hp, at, nearAt}
    stuckLimit = 10,      -- giây không mất máu khi đứng sát -> coi là kẹt
    banSeconds = 25,      -- thời gian cấm mục tiêu kẹt
    maxQuestDist = 1500,  -- quái cách khu quest xa hơn mức này thì bỏ qua
    note = "",
    noteAt = 0,
}

function Q.pickLevelTarget(playerPos)
    local LF = Q.LF
    local now = tick()

    -- Giữ kết quả trong 0.1 giây: vòng farm chạy 20 lần/giây, không cần quét lại toàn bộ quái mỗi lần
    local s0 = LF.sticky
    if LF.lastPickAt and now - LF.lastPickAt < 0.1 and s0 and s0.Parent and (LF.blacklist[s0] or 0) <= now then
        return s0
    end
    LF.lastPickAt = now

    local ef = workspace:FindFirstChild("Enemies")
    if not ef then LF.sticky = nil; return nil end
    if LF.note ~= "" and now - (LF.noteAt or 0) > 15 then LF.note = "" end

    local _, _, questMob, _, questMobPos = GetQuestData()
    local current = LF.sticky

    -- Kiểm tra kẹt cho đúng 1 mục tiêu hiện tại (rẻ, không quét cả bãi quái)
    if current then
        local chum = current:FindFirstChildOfClass("Humanoid")
        local croot = current:FindFirstChild("HumanoidRootPart")
        if chum and croot and chum.Health > 0 then
            local rec = LF.hpRec[current]
            if not rec then
                rec = {hp = chum.Health, at = now}
                LF.hpRec[current] = rec
            end
            if chum.Health < rec.hp then rec.at = now end
            rec.hp = chum.Health
            if (croot.Position - playerPos).Magnitude < 80 then
                rec.nearAt = rec.nearAt or now
            else
                rec.nearAt = nil
            end
            if rec.nearAt and (now - math.max(rec.at, rec.nearAt)) > LF.stuckLimit then
                LF.blacklist[current] = now + LF.banSeconds
                LF.note = ("Kẹt %s -> nghỉ %ds"):format(current.Name, LF.banSeconds)
                LF.noteAt = now
                current = nil
            end
        else
            current = nil
        end
    end

    local best, bestScore = nil, nil
    local children = ef:GetChildren()
    for i = 1, #children do
        local m = children[i]
        if m:IsA("Model") and (LF.blacklist[m] or 0) <= now then
            local root = m:FindFirstChild("HumanoidRootPart")
            local hum = root and m:FindFirstChildOfClass("Humanoid")
            if hum and hum.Health > 0 then
                -- lọc rẻ trước: quái ở xa khu quest bỏ qua, không cần so tên
                local far = questMobPos and (root.Position - questMobPos).Magnitude > LF.maxQuestDist
                if not far then
                    local match = Q.mobMatches(m.Name, questMob)
                    if match > 0 then
                        local dist = (root.Position - playerPos).Magnitude
                        local hpFrac = hum.MaxHealth > 0 and (hum.Health / hum.MaxHealth) or 1
                        -- điểm thấp = tốt: gần hơn, máu thấp hơn, đúng quest hơn
                        local score = dist + hpFrac * 30 + (match == 2 and 0 or 400)
                        if m == current then score = score - 35 end   -- giữ mục tiêu hiện tại
                        if not bestScore or score < bestScore then
                            best, bestScore = m, score
                        end
                    end
                end
            end
        end
    end

    LF.sticky = best
    return best
end


;(function()
-- =========================================================
-- BF ADD-ON: ESP PLAYER + RAID + BRING MOBS
-- Tách scope bằng loadstring để không đụng giới hạn local của main.lua.
-- =========================================================
local MHBFAddon = nil
do
    local source = [===[
local Players           = game:GetService("Players")
local RunService        = game:GetService("RunService")
local UserInputService  = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService      = game:GetService("TweenService")

local Q -- bảng dùng chung (portal Sea 3, transit cổng Thuyền Ma, rejoin...)
-- Khai báo trước: các vòng farm ở trên và UI ở dưới dùng những tên này.
local RAID_FIXED, raidFarmEnabled, isRaidActive
local setRaidHold, setRaidNoclip, restoreCharacterCollision, cancelRaidFlight, stopRaidPositionLock

-- =========================================================
-- BỘ BAY ỔN ĐỊNH (thay Tween CFrame của HumanoidRootPart)
-- =========================================================
_G.__FlyN = _G.__FlyN or 0
local TweenWrap
do
    local Real = TweenService

    local function newFlyTween(hrp, info, props)
        local goalCF = props.CFrame
        local self = { PlaybackState = Enum.PlaybackState.Begin }
        local handlers = {}
        local conn
        local counted = false

        self.Completed = {
            Connect = function(_, fn)
                table.insert(handlers, fn)
                return { Disconnect = function() end }
            end,
        }

        local function finish(state)
            if conn then conn:Disconnect(); conn = nil end
            if counted then
                counted = false
                _G.__FlyN = math.max(0, (_G.__FlyN or 0) - 1)
            end
            self.PlaybackState = state
            for _, fn in ipairs(handlers) do _G.MHSpawn(fn, state) end
        end

        function self:Cancel()
            if self.PlaybackState == Enum.PlaybackState.Playing then
                finish(Enum.PlaybackState.Cancelled)
            end
        end
        function self:Pause() self:Cancel() end
        function self:Destroy() self:Cancel() end

        function self:Play()
            if self.PlaybackState == Enum.PlaybackState.Playing then return end
            self.PlaybackState = Enum.PlaybackState.Playing
            _G.__FlyN = (_G.__FlyN or 0) + 1
            counted = true

            local pos = hrp.Position
            local dist0 = (goalCF.Position - pos).Magnitude
            local speed = math.clamp(dist0 / math.max(info.Time, 0.05), 40, 600)

            local portalAPI = Q and Q.ThirdSeaPortals
            if portalAPI and not _G.__MHThirdSeaPortalBypass then
                local okPlan, plan = pcall(function()
                    return portalAPI.makePlan(hrp.Position, goalCF.Position)
                end)
                if okPlan and plan then
                    self.__MHPortalRouted = true
                    _G.MHSpawn(function()
                        local okRoute, reached = pcall(function()
                            return portalAPI.execute(hrp, goalCF, speed, function()
                                return self.PlaybackState == Enum.PlaybackState.Playing
                            end, plan)
                        end)
                        self.__MHPortalRouted = false
                        if self.PlaybackState == Enum.PlaybackState.Playing then
                            finish(okRoute and reached == true and Enum.PlaybackState.Completed or Enum.PlaybackState.Cancelled)
                        end
                    end)
                    return
                end
            end

            conn = RunService.Heartbeat:Connect(function(dt)
                if not hrp.Parent then finish(Enum.PlaybackState.Cancelled) return end
                dt = math.min(dt, 0.1)
                local actual = hrp.Position
                if (actual - pos).Magnitude > 40 then pos = actual end
                local delta = goalCF.Position - pos
                local d = delta.Magnitude
                local step = speed * dt
                if d <= step then
                    hrp.CFrame = goalCF
                    hrp.AssemblyLinearVelocity = Vector3.zero
                    hrp.AssemblyAngularVelocity = Vector3.zero
                    finish(Enum.PlaybackState.Completed)
                    return
                end
                pos = pos + delta.Unit * step
                hrp.CFrame = (goalCF - goalCF.Position) + pos
                hrp.AssemblyLinearVelocity = Vector3.zero
                hrp.AssemblyAngularVelocity = Vector3.zero
                local ch = hrp.Parent
                if ch then
                    for _, part in ipairs(ch:GetChildren()) do
                        if part:IsA("BasePart") and part.CanCollide then part.CanCollide = false end
                    end
                end
            end)
        end
        return self
    end

    TweenWrap = setmetatable({}, {
        __index = function(_, k)
            if k == "Create" then
                return function(_, inst, info, props)
                    if typeof(inst) == "Instance" and inst.Name == "HumanoidRootPart" and inst:IsA("BasePart")
                        and type(props) == "table" and next(props) == "CFrame" and next(props, "CFrame") == nil then
                        return newFlyTween(inst, info, props)
                    end
                    return Real:Create(inst, info, props)
                end
            end
            local v = Real[k]
            if type(v) == "function" then
                return function(_, ...) return v(Real, ...) end
            end
            return v
        end,
    })
end
local TweenService_ = TweenWrap

local okVIM, VirtualInputManager = pcall(function() return game:GetService("VirtualInputManager") end)
local okVU, VirtualUser          = pcall(function() return game:GetService("VirtualUser") end)

local LocalPlayer = Players.LocalPlayer
if not LocalPlayer then
    Players:GetPropertyChangedSignal("LocalPlayer"):Wait()
    LocalPlayer = Players.LocalPlayer
end

local function getCommF()
    local remotes = ReplicatedStorage:FindFirstChild("Remotes")
    return remotes and remotes:FindFirstChild("CommF_")
end

local function getPlayerRoot()
    local char = LocalPlayer.Character
    return char and char:FindFirstChild("HumanoidRootPart")
end

-- =========================================================
-- LƯU CÀI ĐẶT (file MinhHub_Settings.json)
-- =========================================================
do
    local HttpService = game:GetService("HttpService")
    local SETTINGS_FILE = "MinhHub_Settings.json"
    local data = {}
    pcall(function()
        if type(isfile) == "function" and type(readfile) == "function" and isfile(SETTINGS_FILE) then
            local decoded = HttpService:JSONDecode(readfile(SETTINGS_FILE))
            if type(decoded) == "table" then data = decoded end
        end
    end)
    local store = {data = data}
    function store.save()
        pcall(function()
            if type(writefile) == "function" then
                writefile(SETTINGS_FILE, HttpService:JSONEncode(store.data))
            end
        end)
    end
    -- Dùng chung cấu hình do code main.lua quản lý; không ghi đè store toàn cục.

    if data.autoTeam ~= nil then _G.MinhHubAutoSelectTeam = (data.autoTeam == true) end
    if data.team == "Marines" or data.team == "Pirates" then _G.MinhHubSelectedTeam = data.team end
    if _G.MinhHubAutoSelectTeam == nil then _G.MinhHubAutoSelectTeam = true end
    if _G.MinhHubSelectedTeam == nil then _G.MinhHubSelectedTeam = "Pirates" end
end

-- =========================================================
-- LEVEL & SEA
-- =========================================================
local function getLevel()
    local data = LocalPlayer:FindFirstChild("Data")
    if data and data:FindFirstChild("Level") then
        return data.Level.Value
    end
    return 1
end

local placeId = game.PlaceId
local World1 = (placeId == 2753915549 or placeId == 85211729168715)
local World2 = (placeId == 4442272183 or placeId == 79091703265657)
local World3 = (placeId == 7449423635 or placeId == 100117331123089)
if not (World1 or World2 or World3) then
    local lvl = getLevel()
    if lvl < 700 then World1 = true
    elseif lvl < 1500 then World2 = true
    else World3 = true end
end

-- =========================================================
-- TRẠNG THÁI CHUNG
-- =========================================================
local targetEnemy = nil
local currentFlyTween = nil
local currentRaidTween = nil

local autoAfkEnabled          = false
local autoHakiEnabled         = false
local autoObservationEnabled  = false
local autoRaceV3Enabled       = false
local autoRaceV4Enabled       = false
local autoRaidEnabled         = false
local autoBuyChipEnabled      = false
local autoStartRaidEnabled    = false
local selectedRaidChip        = "Flame"
local fastAttackEnabled       = false
local maxAttackTargets        = 2
local flySpeed                = 190
local selectedWeapon          = "Melee"
local weaponTypes             = {"Melee", "Sword", "Blox Fruit", "Gun"}

-- Khai báo trước vì các vòng farm được tạo ở phía trên phần định nghĩa hàm.
local equipSelectedWeapon
local flyTo, cancelFarmTween

local FA = {
    playerEnabled    = false,
    maxPlayers       = 2,
    auto             = false,
    interval         = 0.05,
    gunClickEnabled  = false,
    gunClickInterval = 0.07,
}

_G.SelectChip         = "Flame"
_G.AutoBuyChip        = false
_G.StartRaid          = false
_G.Dungeon            = false
_G.AutoLawRaid        = false
_G.RaidKillAura       = true
_G.RaidKillAuraIsland = 4
_G.RaidKillAuraReset  = false -- không ép Humanoid.Health = 0 trong vòng gom

local raidChipsList = {
    "Flame", "Ice", "Quake", "Light", "Dark",
    "Spider", "Magma", "Buddha", "Sand", "Dough", "Phoenix"
}

-- =========================================================
-- FARM MOBS (TAB FARM)
-- =========================================================
local autoFarmEnabled   = false
local farmHeight        = 8
local farmBringEnabled  = false
local farmStatus        = "Idle"
local farmSession       = 0
local farmLockConn      = nil
local farmLockMob       = nil
_G.AutoFarmMobs         = false
_G.FarmBring            = false

local function getMobHeadPos(mob)
    if not mob then return nil end
    local head = mob:FindFirstChild("Head")
    if head and head:IsA("BasePart") then
        return head.Position + Vector3.new(0, farmHeight, 0)
    end
    local mh = mob:FindFirstChild("HumanoidRootPart")
    if mh then
        return mh.Position + Vector3.new(0, 3 + farmHeight, 0)
    end
    return nil
end

local function getNearestMob(maxDist)
    local hrp = getPlayerRoot()
    if not hrp then return nil end
    local folder = workspace:FindFirstChild("Enemies")
    if not folder then return nil end
    local best, bestD = nil, maxDist or 2500
    for _, m in ipairs(folder:GetChildren()) do
        if m:IsA("Model") then
            local hum = m:FindFirstChildOfClass("Humanoid")
            local mh = m:FindFirstChild("HumanoidRootPart")
            if hum and mh and hum.Health > 0 then
                local d = (mh.Position - hrp.Position).Magnitude
                if d < bestD then bestD, best = d, m end
            end
        end
    end
    return best
end

-- =========================================================
-- BỘ GOM QUÁI DÙNG CHUNG: FARM THƯỜNG / BONES / KATAKURI / RAID
-- Chạy theo nhịp, giới hạn mục tiêu và xếp quái thành vòng để tránh
-- chồng nhiều Humanoid vào một CFrame gây giật/đứng hình.
-- =========================================================
local BRING_SCAN_INTERVAL = 0.28
local BRING_MAX_TARGETS = 10
local BRING_RADIUS = 320
local BRING_MOVE_EPSILON = 4.0
local bringNextScanAt = 0
local bringSlots = setmetatable({}, {__mode = "k"})
local bringNextSlot = 0
local bringSimulationRadiusNextAt = 0

local function refreshBringSimulationRadius()
    local now = tick()
    if now < bringSimulationRadiusNextAt then return end
    bringSimulationRadiusNextAt = now + 2
    pcall(function()
        if type(sethiddenproperty) == "function" then
            sethiddenproperty(LocalPlayer, "SimulationRadius", math.huge)
        end
    end)
end

local function bringMobsStable(anchorPos, radius, maxTargets, filterFn)
    if typeof(anchorPos) ~= "Vector3" then return {} end

    local now = tick()
    if now < bringNextScanAt then return {} end
    bringNextScanAt = now + BRING_SCAN_INTERVAL

    local folder = workspace:FindFirstChild("Enemies")
    if not folder then return {} end
    refreshBringSimulationRadius()

    local scanRadius = math.max(1, tonumber(radius) or 350)
    local limit = math.clamp(math.floor(tonumber(maxTargets) or BRING_MAX_TARGETS), 1, BRING_MAX_TARGETS)
    local candidates = {}

    for _, mob in ipairs(folder:GetChildren()) do
        if mob:IsA("Model") then
            local hum = mob:FindFirstChildOfClass("Humanoid")
            local root = mob:FindFirstChild("HumanoidRootPart")
            if hum and root and hum.Health > 0 then
                local distance = (root.Position - anchorPos).Magnitude
                if distance <= scanRadius then
                    local allowed = true
                    if type(filterFn) == "function" then
                        local okFilter, result = pcall(filterFn, mob, root, hum)
                        allowed = okFilter and result == true
                    end
                    if allowed then
                        candidates[#candidates + 1] = {
                            model = mob,
                            root = root,
                            humanoid = hum,
                            distance = distance,
                        }
                    end
                end
            end
        end
    end

    table.sort(candidates, function(a, b)
        return a.distance < b.distance
    end)

    -- Chỉ tính những quái cần di chuyển vào giới hạn mỗi nhịp.
    -- Quái đã ở đúng vị trí không chiếm slot xử lý, nên các nhóm phía sau
    -- vẫn lần lượt được gom thay vì 10 quái đầu luôn chiếm danh sách.
    local gathered = {}
    local moved = 0
    for _, item in ipairs(candidates) do
        local slot = bringSlots[item.model]
        if not slot then
            bringNextSlot = (bringNextSlot % 32) + 1
            slot = bringNextSlot
            bringSlots[item.model] = slot
        end

        local ring = math.floor((slot - 1) / 8)
        local positionInRing = (slot - 1) % 8
        local angle = (positionInRing / 8) * math.pi * 2
        local spread = 5 + ring * 3
        local destination = anchorPos + Vector3.new(math.cos(angle) * spread, 0, math.sin(angle) * spread)
        local offset = (item.root.Position - destination).Magnitude

        if offset > BRING_MOVE_EPSILON and moved < limit then
            local okMove = pcall(function()
                item.root.CFrame = CFrame.new(destination)
                item.root.AssemblyLinearVelocity = Vector3.zero
                item.root.AssemblyAngularVelocity = Vector3.zero
            end)
            if okMove then
                moved += 1
                gathered[#gathered + 1] = item
            end
        end
        if moved >= limit then break end
    end

    return gathered
end

local function farmBringMobs(anchorPos, radius, filterFn, maxTargets)
    return bringMobsStable(anchorPos, radius or 350, maxTargets or BRING_MAX_TARGETS, filterFn)
end

local function stopFarmHeadLock()
    farmLockMob = nil
    if farmLockConn then
        pcall(function() farmLockConn:Disconnect() end)
        farmLockConn = nil
    end
end

local function startFarmHeadLock(mob)
    farmLockMob = mob
    if farmLockConn then return end
    farmLockConn = RunService.Heartbeat:Connect(function()
        -- Head-lock phải chạy cho cả Auto Farm Mobs, Bones và Katakuri/Cake.
        -- Trước đây chỉ kiểm tra autoFarmEnabled nên hai chế độ đặc biệt không được giữ vị trí.
        local farmLockEnabled = autoFarmEnabled
            or _G.AutoFarmMobs
            or _G.AutoFarmBones
            or _G.AutoFarmKuri
            or _G.AutoFarmKatakuri
        if not farmLockEnabled then
            stopFarmHeadLock()
            return
        end
        if not farmLockMob or not farmLockMob.Parent then return end
        local root = getPlayerRoot()
        local pos = getMobHeadPos(farmLockMob)
        if not root or not pos then return end
        local mHum = farmLockMob:FindFirstChildOfClass("Humanoid")
        if not mHum or mHum.Health <= 0 then return end
        root.CFrame = CFrame.new(pos)
        root.AssemblyLinearVelocity = Vector3.zero
        root.AssemblyAngularVelocity = Vector3.zero
    end)
end

_G.MHSpawn(function()
    while task.wait(0.1) do
        pcall(function()
            if not autoFarmEnabled and not _G.AutoFarmMobs then
                if farmStatus ~= "Idle" then farmStatus = "Idle" end
                stopFarmHeadLock()
                return
            end
            if (RAID_FIXED and RAID_FIXED.running)
                or (type(raidFarmEnabled) == "function" and type(isRaidActive) == "function"
                    and raidFarmEnabled() and isRaidActive()) then
                farmStatus = "Tạm dừng (đang Raid)"
                stopFarmHeadLock()
                return
            end
            if _G.AutoLawRaid then
                farmStatus = "Tạm dừng (Law Raid)"
                stopFarmHeadLock()
                return
            end

            local mySession = farmSession
            local hrp = getPlayerRoot()
            local hum = LocalPlayer.Character and LocalPlayer.Character:FindFirstChildOfClass("Humanoid")
            if not hrp or not hum or hum.Health <= 0 then
                farmStatus = "Chờ nhân vật..."
                stopFarmHeadLock()
                return
            end

            pcall(function()
                if type(equipSelectedWeapon) == "function" then equipSelectedWeapon() end
            end)
            local mob = getNearestMob(3000)
            if not mob or not mob.Parent then
                targetEnemy = nil
                stopFarmHeadLock()
                farmStatus = "Không thấy quái gần..."
                return
            end

            local mh = mob:FindFirstChild("HumanoidRootPart")
            local mHum = mob:FindFirstChildOfClass("Humanoid")
            if not mh or not mHum or mHum.Health <= 0 then
                targetEnemy = nil
                stopFarmHeadLock()
                return
            end

            targetEnemy = mob
            local dest = getMobHeadPos(mob)
            if not dest then return end
            local dist = (hrp.Position - dest).Magnitude

            if farmBringEnabled or _G.FarmBring then
                farmBringMobs(mh.Position, BRING_RADIUS, function(otherMob)
                    return otherMob ~= mob
                end)
            end

            if dist > 10 then
                stopFarmHeadLock()
                farmStatus = "Bay lên đầu: " .. tostring(mob.Name)
                if type(cancelFarmTween) == "function" then cancelFarmTween() end
                local spd = math.clamp(flySpeed or 190, 60, 350)
                local duration = math.max(0.08, dist / spd)
                local tw = TweenService_:Create(hrp, TweenInfo.new(duration, Enum.EasingStyle.Linear), {
                    CFrame = CFrame.new(dest)
                })
                currentFlyTween = tw
                tw:Play()
                local t0 = tick()
                while tw.PlaybackState == Enum.PlaybackState.Playing
                    and tick() - t0 < duration + 1.2
                    and autoFarmEnabled
                    and mySession == farmSession do
                    if not mob.Parent or not mHum or mHum.Health <= 0 then break end
                    local live = getMobHeadPos(mob)
                    if live and (live - dest).Magnitude > 4 then
                        dest = live
                        pcall(function() tw:Cancel() end)
                        break
                    end
                    task.wait()
                end
                if currentFlyTween == tw then currentFlyTween = nil end
                if tw.PlaybackState == Enum.PlaybackState.Playing then pcall(function() tw:Cancel() end) end
            else
                farmStatus = "Farm đầu: " .. tostring(mob.Name) .. " (" .. math.floor(mHum.Health) .. " HP)"
                startFarmHeadLock(mob)
            end
        end)
    end
end)

-- =========================================================
-- FARM BONES + FARM KATAKURI (CAKE)
-- =========================================================
local autoBonesEnabled = false
local autoKuriEnabled  = false  -- Farm Katakuri / Cake Land
local bonesStatus = "Idle"
local kuriStatus  = "Idle"
_G.AutoFarmBones = false
_G.AutoFarmKuri  = false
_G.AutoFarmKatakuri = false

-- Quái drop Bones (Haunted Castle - Sea 3)
local BONE_MOBS = {
    ["Reborn Skeleton"] = true,
    ["Living Zombie"] = true,
    ["Posessed Mummy"] = true,
    ["Possessed Mummy"] = true,
    ["Demonic Soul"] = true,
    ["Skeleton"] = true,
    ["Zombie"] = true,
}
-- Vùng Haunted Castle (Sea 3)
local BONE_AREA = CFrame.new(-9517.0, 172.0, 6079.0)
local BONE_RADIUS = 450

-- Quái Cake / Katakuri island (Sea 3)
local KURI_MOBS = {
    ["Cookie Crafter"] = true,
    ["Cake Guard"] = true,
    ["Baking Staff"] = true,
    ["Head Baker"] = true,
    ["Cake Prince"] = true,
    ["Dough King"] = true,
    ["Cookie"] = true,
    ["Baker"] = true,
}
local KURI_AREA = CFrame.new(-2092.0, 70.0, -12161.0)
local KURI_RADIUS = 550

local function isBoneMob(name)
    if not name then return false end
    if BONE_MOBS[name] then return true end
    local lower = string.lower(name)
    if string.find(lower, "skeleton", 1, true) then return true end
    if string.find(lower, "zombie", 1, true) then return true end
    if string.find(lower, "mummy", 1, true) then return true end
    if string.find(lower, "demonic soul", 1, true) then return true end
    return false
end

local function isKuriMob(name)
    if not name then return false end
    if KURI_MOBS[name] then return true end
    local lower = string.lower(name)
    if string.find(lower, "cookie", 1, true) then return true end
    if string.find(lower, "cake", 1, true) then return true end
    if string.find(lower, "baker", 1, true) then return true end
    if string.find(lower, "baking", 1, true) then return true end
    return false
end

local function getNamedMobNear(filterFn, areaCF, radius, maxDist)
    local hrp = getPlayerRoot()
    if not hrp then return nil end
    local folder = workspace:FindFirstChild("Enemies")
    if not folder then return nil end
    local best, bestD = nil, maxDist or 3500
    local areaPos = areaCF and areaCF.Position
    for _, m in ipairs(folder:GetChildren()) do
        if m:IsA("Model") and filterFn(m.Name) then
            local hum = m:FindFirstChildOfClass("Humanoid")
            local mh = m:FindFirstChild("HumanoidRootPart")
            if hum and mh and hum.Health > 0 then
                local okArea = true
                if areaPos and radius then
                    okArea = (mh.Position - areaPos).Magnitude <= radius
                end
                if okArea then
                    local d = (mh.Position - hrp.Position).Magnitude
                    if d < bestD then bestD, best = d, m end
                end
            end
        end
    end
    -- Chỉ chọn mob thuộc đúng khu farm, không lấy mob ở đảo khác.
    return best
end

local function goToFarmArea(areaCF, statusRef, enabledFn)
    local hrp = getPlayerRoot()
    if not hrp or not areaCF then
        statusRef.value = "Không tìm thấy nhân vật / khu farm"
        return false
    end

    local dist = (hrp.Position - areaCF.Position).Magnitude
    if dist <= 80 then
        statusRef.value = "Đã đến khu farm"
        return true
    end

    statusRef.value = "Đang bay đến đảo farm..."
    pcall(function()
        LocalPlayer:RequestStreamAroundAsync(areaCF.Position)
    end)

    -- Thử cổng Sea 3 trước nếu khoảng cách rất xa, sau đó vẫn bay nốt tới đảo.
    if World3 and dist > 3000 then
        local commF = getCommF()
        if commF then
            pcall(function()
                commF:InvokeServer("requestEntrance", areaCF.Position)
            end)
            task.wait(0.8)
            hrp = getPlayerRoot()
            if not hrp then
                statusRef.value = "Đang chờ nhân vật sau khi qua cổng..."
                return false
            end
        end
    end

    -- Không dịch chuyển CFrame tức thời: luôn dùng luồng bay chung.
    if type(flyTo) ~= "function" then
        statusRef.value = "Hàm bay chưa sẵn sàng"
        return false
    end

    flyTo(areaCF * CFrame.new(0, 20, 0), math.clamp(flySpeed or 190, 60, 350), function()
        return enabledFn() and getPlayerRoot() ~= nil
    end)

    hrp = getPlayerRoot()
    local arrived = hrp ~= nil and (hrp.Position - areaCF.Position).Magnitude <= 120
    statusRef.value = arrived and "Đã đến đảo farm" or "Chưa đến được đảo - đang thử lại"
    return arrived
end

local function farmSpecialLoop(opts)
    -- opts: enabledFn, setStatus, areaCF, filterFn, label, radius
    local session = 0
    _G.MHSpawn(function()
        while task.wait(0.12) do
            local ok, err = pcall(function()
                if not opts.enabledFn() then
                    opts.setStatus("Idle")
                    return
                end
                -- Tạm dừng khi Raid / Law / farm mobs thường (ưu tiên)
                if RAID_FIXED and RAID_FIXED.running then
                    opts.setStatus("Tạm dừng (Raid)")
                    return
                end
                if type(raidFarmEnabled) == "function" and type(isRaidActive) == "function"
                    and raidFarmEnabled() and isRaidActive() then
                    opts.setStatus("Tạm dừng (Raid)")
                    return
                end
                if _G.AutoLawRaid then
                    opts.setStatus("Tạm dừng (Law)")
                    return
                end
                if autoFarmEnabled or _G.AutoFarmMobs then
                    opts.setStatus("Tạm dừng (Farm Mobs)")
                    return
                end

                if not (World2 or World3) then
                    opts.setStatus("Chỉ Sea 2/3")
                    return
                end
                -- Bones / Kuri chủ yếu Sea 3
                if not World3 then
                    opts.setStatus("Cần Sea 3")
                    return
                end

                local hrp = getPlayerRoot()
                local hum = LocalPlayer.Character and LocalPlayer.Character:FindFirstChildOfClass("Humanoid")
                if not hrp or not hum or hum.Health <= 0 then
                    opts.setStatus("Chờ nhân vật...")
                    return
                end

                pcall(function()
                    if type(equipSelectedWeapon) == "function" then equipSelectedWeapon() end
                end)

                -- Tới khu nếu chưa gần
                local areaPos = opts.areaCF.Position
                if (hrp.Position - areaPos).Magnitude > (opts.radius or 450) then
                    local statusBox = { value = opts.label .. ": đang bay đến đảo..." }
                    opts.setStatus(statusBox.value)
                    goToFarmArea(opts.areaCF, statusBox, opts.enabledFn)
                    opts.setStatus(opts.label .. ": " .. statusBox.value)
                    return
                end

                local mob = getNamedMobNear(opts.filterFn, opts.areaCF, opts.radius, 4000)
                if not mob then
                    -- đứng giữa khu chờ spawn
                    targetEnemy = nil
                    if type(stopFarmHeadLock) == "function" then stopFarmHeadLock() end
                    opts.setStatus(opts.label .. ": chờ quái spawn...")
                    local dest = opts.areaCF * CFrame.new(0, 25, 0)
                    if (hrp.Position - dest.Position).Magnitude > 40 then
                        if type(flyTo) == "function" then
                            flyTo(dest, math.clamp(flySpeed or 190, 60, 350), opts.enabledFn)
                        end
                    end
                    return
                end

                local mh = mob:FindFirstChild("HumanoidRootPart")
                local mHum = mob:FindFirstChildOfClass("Humanoid")
                if not mh or not mHum or mHum.Health <= 0 then
                    targetEnemy = nil
                    return
                end

                targetEnemy = mob
                local dest = getMobHeadPos and getMobHeadPos(mob) or (mh.Position + Vector3.new(0, farmHeight or 8, 0))
                local dist = (hrp.Position - dest).Magnitude

                if farmBringEnabled or _G.FarmBring then
                    if type(farmBringMobs) == "function" then
                        farmBringMobs(mh.Position, BRING_RADIUS, function(otherMob)
                            return otherMob ~= mob and opts.filterFn(otherMob.Name)
                        end, BRING_MAX_TARGETS)
                    end
                end

                if dist > 12 then
                    if type(stopFarmHeadLock) == "function" then stopFarmHeadLock() end
                    opts.setStatus(opts.label .. ": bay lên đầu " .. tostring(mob.Name))
                    if type(cancelFarmTween) == "function" then cancelFarmTween() end
                    local spd = math.clamp(flySpeed or 190, 60, 350)
                    local duration = math.max(0.08, dist / spd)
                    local tw = TweenService_:Create(hrp, TweenInfo.new(duration, Enum.EasingStyle.Linear), {
                        CFrame = CFrame.new(dest)
                    })
                    currentFlyTween = tw
                    tw:Play()
                    local t0 = tick()
                    while tw.PlaybackState == Enum.PlaybackState.Playing
                        and tick() - t0 < duration + 1.2
                        and opts.enabledFn() do
                        if not mob.Parent or not mHum or mHum.Health <= 0 then break end
                        task.wait()
                    end
                    if currentFlyTween == tw then currentFlyTween = nil end
                    if tw.PlaybackState == Enum.PlaybackState.Playing then pcall(function() tw:Cancel() end) end
                else
                    opts.setStatus(opts.label .. ": " .. tostring(mob.Name) .. " (" .. math.floor(mHum.Health) .. " HP)")
                    if type(startFarmHeadLock) == "function" then
                        startFarmHeadLock(mob)
                    else
                        hrp.CFrame = CFrame.new(dest)
                        hrp.AssemblyLinearVelocity = Vector3.zero
                    end
                end
            end)
            if not ok then
                opts.setStatus("Lỗi: " .. tostring(err))
            end
        end
    end)
end

-- Bones loop
farmSpecialLoop({
    label = "Bones",
    areaCF = BONE_AREA,
    radius = BONE_RADIUS,
    filterFn = isBoneMob,
    enabledFn = function()
        return autoBonesEnabled or _G.AutoFarmBones
    end,
    setStatus = function(s)
        bonesStatus = s
        if autoBonesEnabled or _G.AutoFarmBones then
            farmStatus = s
        end
    end,
})

-- Katakuri / Cake loop
farmSpecialLoop({
    label = "Kuri/Cake",
    areaCF = KURI_AREA,
    radius = KURI_RADIUS,
    filterFn = isKuriMob,
    enabledFn = function()
        return autoKuriEnabled or _G.AutoFarmKuri or _G.AutoFarmKatakuri
    end,
    setStatus = function(s)
        kuriStatus = s
        if autoKuriEnabled or _G.AutoFarmKuri or _G.AutoFarmKatakuri then
            farmStatus = s
        end
    end,
})

-- =========================================================
-- ESP PLAYER (tracer + khung trắng/đen)
-- ScreenGui + Highlight (ổn định trên mọi executor Blox Fruits)
-- Drawing API dùng thêm nếu có
-- =========================================================
local ESP = {
    enabled      = false,
    tracers      = true,
    boxes        = true,
    names        = true,
    maxDistance  = 4000,
    objects      = {},
}
_G.MHEsp = ESP

local hasDrawing = false
pcall(function()
    if typeof(Drawing) == "table" and type(Drawing.new) == "function" then
        local t = Drawing.new("Line")
        if t then
            hasDrawing = true
            pcall(function() t:Remove() end)
        end
    end
end)

local espGuiParent
pcall(function()
    if gethui then espGuiParent = gethui() end
end)
if not espGuiParent then
    pcall(function() espGuiParent = game:GetService("CoreGui") end)
end
if not espGuiParent then
    espGuiParent = LocalPlayer:WaitForChild("PlayerGui")
end

local espScreen = Instance.new("ScreenGui")
espScreen.Name = "MinhHubESP"
espScreen.ResetOnSpawn = false
espScreen.IgnoreGuiInset = true
espScreen.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
espScreen.DisplayOrder = 1000
espScreen.Enabled = true
pcall(function()
    if syn and syn.protect_gui then syn.protect_gui(espScreen) end
end)
pcall(function()
    if protect_gui then protect_gui(espScreen) end
end)
espScreen.Parent = espGuiParent

local function espDestroyObj(obj)
    if not obj then return end
    pcall(function()
        if typeof(obj) == "Instance" then
            obj:Destroy()
        elseif type(obj) == "table" or type(obj) == "userdata" then
            if obj.Remove then obj:Remove()
            elseif obj.Destroy then obj:Destroy() end
        end
    end)
end

local function espClearPlayer(plr)
    local pack = ESP.objects[plr]
    if not pack then return end
    for _, obj in pairs(pack) do
        espDestroyObj(obj)
    end
    ESP.objects[plr] = nil
end

local function espClearAll()
    for plr in pairs(ESP.objects) do
        espClearPlayer(plr)
    end
    ESP.objects = {}
end
_G.MHEspClear = espClearAll

local function espWorldToScreen(pos)
    local cam = workspace.CurrentCamera
    if not cam then return Vector2.zero, false end
    local v, onScreen = cam:WorldToViewportPoint(pos)
    return Vector2.new(v.X, v.Y), (onScreen and v.Z > 0)
end

local function makeDraw(kind, props)
    if not hasDrawing then return nil end
    local ok, d = pcall(function() return Drawing.new(kind) end)
    if not ok or not d then return nil end
    for k, v in pairs(props or {}) do
        pcall(function() d[k] = v end)
    end
    return d
end

local function espEnsure(plr)
    if ESP.objects[plr] then return ESP.objects[plr] end
    local pack = {}

    -- === ScreenGui box (đen ngoài + trắng trong) ===
    local box = Instance.new("Frame")
    box.Name = "Box_" .. plr.Name
    box.BackgroundTransparency = 1
    box.BorderSizePixel = 0
    box.Visible = false
    box.ZIndex = 10
    box.Parent = espScreen
    local stBlack = Instance.new("UIStroke")
    stBlack.Thickness = 3
    stBlack.Color = Color3.new(0, 0, 0)
    stBlack.LineJoinMode = Enum.LineJoinMode.Miter
    stBlack.Parent = box
    local stWhite = Instance.new("UIStroke")
    stWhite.Thickness = 1.5
    stWhite.Color = Color3.new(1, 1, 1)
    stWhite.LineJoinMode = Enum.LineJoinMode.Miter
    stWhite.Parent = box
    pack.guiBox = box

    -- === Tracer line ===
    local line = Instance.new("Frame")
    line.Name = "Tracer_" .. plr.Name
    line.AnchorPoint = Vector2.new(0.5, 0.5)
    line.BackgroundColor3 = Color3.new(1, 1, 1)
    line.BorderSizePixel = 0
    line.Visible = false
    line.ZIndex = 9
    line.Parent = espScreen
    local lineStroke = Instance.new("UIStroke")
    lineStroke.Thickness = 2
    lineStroke.Color = Color3.new(0, 0, 0)
    lineStroke.Parent = line
    pack.guiTracer = line

    -- === Name label ===
    local lbl = Instance.new("TextLabel")
    lbl.Name = "Name_" .. plr.Name
    lbl.BackgroundTransparency = 1
    lbl.Font = Enum.Font.GothamBold
    lbl.TextSize = 14
    lbl.TextColor3 = Color3.new(1, 1, 1)
    lbl.TextStrokeTransparency = 0
    lbl.TextStrokeColor3 = Color3.new(0, 0, 0)
    lbl.TextXAlignment = Enum.TextXAlignment.Center
    lbl.Visible = false
    lbl.ZIndex = 11
    lbl.Parent = espScreen
    pack.guiName = lbl

    -- === Highlight 3D outline ===
    local hl = Instance.new("Highlight")
    hl.Name = "HL_" .. plr.Name
    hl.FillColor = Color3.new(1, 1, 1)
    hl.FillTransparency = 0.85
    hl.OutlineColor = Color3.new(1, 1, 1)
    hl.OutlineTransparency = 0
    hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
    hl.Enabled = false
    hl.Parent = espScreen
    pack.highlight = hl

    -- === Drawing extras (nếu executor hỗ trợ) ===
    if hasDrawing then
        pack.dBoxO = makeDraw("Square", {Thickness=3, Filled=false, Color=Color3.new(0,0,0), Transparency=0, Visible=false})
        pack.dBoxI = makeDraw("Square", {Thickness=1, Filled=false, Color=Color3.new(1,1,1), Transparency=0, Visible=false})
        pack.dLineO = makeDraw("Line", {Thickness=3, Color=Color3.new(0,0,0), Transparency=0, Visible=false})
        pack.dLineI = makeDraw("Line", {Thickness=1, Color=Color3.new(1,1,1), Transparency=0, Visible=false})
        pack.dName = makeDraw("Text", {
            Size=16, Center=true, Outline=true,
            OutlineColor=Color3.new(0,0,0), Color=Color3.new(1,1,1),
            Font=2, Transparency=0, Visible=false,
        })
    end

    ESP.objects[plr] = pack
    return pack
end

local function espUpdate()
    if not ESP.enabled then
        if next(ESP.objects) ~= nil then
            espClearAll()
        end
        return
    end

    local cam = workspace.CurrentCamera
    if not cam then return end
    local myRoot = getPlayerRoot()
    local vp = cam.ViewportSize
    local screenTop = Vector2.new(vp.X * 0.5, 2)
    local seen = {}

    for _, plr in ipairs(Players:GetPlayers()) do
        if plr ~= LocalPlayer then
            local char = plr.Character
            if char then
                local hum = char:FindFirstChildOfClass("Humanoid")
                local root = char:FindFirstChild("HumanoidRootPart")
                local head = char:FindFirstChild("Head")
                if hum and root and hum.Health > 0 then
                    local dist = 0
                    if myRoot then
                        dist = (root.Position - myRoot.Position).Magnitude
                    end
                    if dist <= ESP.maxDistance then
                        seen[plr] = true
                        local pack = espEnsure(plr)

                        local topWorld = head and (head.Position + Vector3.new(0, 0.8, 0)) or (root.Position + Vector3.new(0, 2.2, 0))
                        local botWorld = root.Position - Vector3.new(0, 3.0, 0)
                        local midWorld = root.Position

                        local top2d, onT = espWorldToScreen(topWorld)
                        local bot2d, onB = espWorldToScreen(botWorld)
                        local mid2d, onM = espWorldToScreen(midWorld)
                        local onScreen = onT or onB or onM

                        -- BOX 2D
                        if ESP.boxes and onScreen and onT and onB then
                            local h = math.abs(top2d.Y - bot2d.Y)
                            local w = math.max(h * 0.55, 16)
                            local y = math.min(top2d.Y, bot2d.Y)
                            local x = mid2d.X - w * 0.5
                            pack.guiBox.Size = UDim2.fromOffset(w, math.max(h, 22))
                            pack.guiBox.Position = UDim2.fromOffset(x, y)
                            pack.guiBox.Visible = true
                            if pack.dBoxO and pack.dBoxI then
                                local size = Vector2.new(w, math.max(h, 22))
                                local pos = Vector2.new(x, y)
                                pcall(function()
                                    pack.dBoxO.Size = size; pack.dBoxO.Position = pos; pack.dBoxO.Visible = true
                                    pack.dBoxI.Size = size; pack.dBoxI.Position = pos; pack.dBoxI.Visible = true
                                end)
                            end
                        else
                            pack.guiBox.Visible = false
                            if pack.dBoxO then pcall(function() pack.dBoxO.Visible = false end) end
                            if pack.dBoxI then pcall(function() pack.dBoxI.Visible = false end) end
                        end

                        -- TRACER
                        if ESP.tracers and onScreen and onM then
                            local delta = mid2d - screenTop
                            local length = delta.Magnitude
                            local mid = (screenTop + mid2d) * 0.5
                            local angle = math.deg(math.atan2(delta.Y, delta.X))
                            pack.guiTracer.Size = UDim2.fromOffset(math.max(length, 1), 2)
                            pack.guiTracer.Position = UDim2.fromOffset(mid.X, mid.Y)
                            pack.guiTracer.Rotation = angle
                            pack.guiTracer.Visible = true
                            if pack.dLineO and pack.dLineI then
                                pcall(function()
                                    pack.dLineO.From = screenTop; pack.dLineO.To = mid2d; pack.dLineO.Visible = true
                                    pack.dLineI.From = screenTop; pack.dLineI.To = mid2d; pack.dLineI.Visible = true
                                end)
                            end
                        else
                            pack.guiTracer.Visible = false
                            if pack.dLineO then pcall(function() pack.dLineO.Visible = false end) end
                            if pack.dLineI then pcall(function() pack.dLineI.Visible = false end) end
                        end

                        -- NAME
                        if ESP.names and onScreen and onT then
                            pack.guiName.Text = string.format("%s [%.0fm]", plr.Name, dist)
                            pack.guiName.Size = UDim2.fromOffset(220, 18)
                            pack.guiName.Position = UDim2.fromOffset(mid2d.X - 110, math.min(top2d.Y, bot2d.Y) - 20)
                            pack.guiName.Visible = true
                            if pack.dName then
                                pcall(function()
                                    pack.dName.Text = pack.guiName.Text
                                    pack.dName.Position = Vector2.new(mid2d.X, math.min(top2d.Y, bot2d.Y) - 18)
                                    pack.dName.Visible = true
                                end)
                            end
                        else
                            pack.guiName.Visible = false
                            if pack.dName then pcall(function() pack.dName.Visible = false end) end
                        end

                        -- HIGHLIGHT 3D
                        if ESP.boxes then
                            pack.highlight.Adornee = char
                            pack.highlight.Enabled = true
                            pack.highlight.OutlineColor = Color3.new(1, 1, 1)
                        else
                            pack.highlight.Enabled = false
                            pack.highlight.Adornee = nil
                        end
                    end
                end
            end
        end
    end

    for plr, pack in pairs(ESP.objects) do
        if not seen[plr] then
            if pack.guiBox then pack.guiBox.Visible = false end
            if pack.guiTracer then pack.guiTracer.Visible = false end
            if pack.guiName then pack.guiName.Visible = false end
            if pack.highlight then
                pack.highlight.Enabled = false
                pack.highlight.Adornee = nil
            end
            if pack.dBoxO then pcall(function() pack.dBoxO.Visible = false end) end
            if pack.dBoxI then pcall(function() pack.dBoxI.Visible = false end) end
            if pack.dLineO then pcall(function() pack.dLineO.Visible = false end) end
            if pack.dLineI then pcall(function() pack.dLineI.Visible = false end) end
            if pack.dName then pcall(function() pack.dName.Visible = false end) end
            if not plr.Parent then
                espClearPlayer(plr)
            end
        end
    end
end

RunService.RenderStepped:Connect(function()
    pcall(espUpdate)
end)

Players.PlayerRemoving:Connect(function(plr)
    espClearPlayer(plr)
end)

_G.MHEspDebug = function()
    local n = 0
    for _ in pairs(ESP.objects) do n = n + 1 end
    return {
        enabled = ESP.enabled,
        hasDrawing = hasDrawing,
        tracked = n,
        players = #Players:GetPlayers() - 1,
        guiParent = espScreen.Parent and espScreen.Parent:GetFullName() or "nil",
        guiEnabled = espScreen.Enabled,
    }
end

-- =========================================================
-- HÀM BAY CHUNG
-- =========================================================
cancelFarmTween = function()
    if currentFlyTween then pcall(function() currentFlyTween:Cancel() end); currentFlyTween = nil end
end

local function stopAllFlying()
    cancelFarmTween()
    if currentRaidTween then pcall(function() currentRaidTween:Cancel() end); currentRaidTween = nil end
    pcall(function()
        local hrp = getPlayerRoot()
        if hrp then
            hrp.AssemblyLinearVelocity = Vector3.zero
            hrp.AssemblyAngularVelocity = Vector3.zero
        end
    end)
end

flyTo = function(targetCFrame, speed, keepGoing)
    local character = LocalPlayer.Character
    if not character or not character:FindFirstChild("HumanoidRootPart") then return end
    local hrp = character.HumanoidRootPart
    local spd = speed or flySpeed or 190
    local distance = (hrp.Position - targetCFrame.Position).Magnitude

    cancelFarmTween()
    if currentRaidTween then pcall(function() currentRaidTween:Cancel() end); currentRaidTween = nil end

    if distance > 10 then
        local duration = distance / spd
        local tw = TweenService_:Create(hrp, TweenInfo.new(duration, Enum.EasingStyle.Linear), {CFrame = targetCFrame})
        currentRaidTween = tw
        tw:Play()
        local t0 = tick()
        local waitAllowance = tw.__MHPortalRouted and 30 or 1.5
        while tw.PlaybackState == Enum.PlaybackState.Playing and tick() - t0 < duration + waitAllowance do
            if keepGoing and not keepGoing() then break end
            task.wait()
        end
        if currentRaidTween == tw then currentRaidTween = nil end
        if tw.PlaybackState == Enum.PlaybackState.Playing then tw:Cancel() end
    else
        hrp.CFrame = targetCFrame
    end
end

-- ANTI-AFK
LocalPlayer.Idled:Connect(function()
    if autoAfkEnabled and okVU and VirtualUser then
        VirtualUser:Button2Down(Vector2.new(0, 0), workspace.CurrentCamera.CFrame)
        task.wait(1)
        VirtualUser:Button2Up(Vector2.new(0, 0), workspace.CurrentCamera.CFrame)
    end
end)

-- =========================================================
-- ĐIỀU PHỐI CỔNG (Sea 2 Thuyền Ma) - dùng chung cho Raid
-- =========================================================
Q = { QUEST_DEBUG = false }

function Q.qlog(...)
    if Q.QUEST_DEBUG then print("[Q]", ...) end
end

Q.CURSED_SHIP_CONFIRM_SECONDS = 0.55
Q.CursedShipTargetSideStates = Q.CursedShipTargetSideStates or {}

function Q.isCursedShipPosition(pos)
    return pos ~= nil
        and pos.X >= 500 and pos.X <= 1700
        and pos.Z >= 32200 and pos.Z <= 34100
end

function Q.getStableCursedShipTargetSide(pos, sourceKey, forceInside)
    local rawInside = forceInside == true or Q.isCursedShipPosition(pos)
    local key = tostring(sourceKey or "default")
    local now = tick()
    local states = Q.CursedShipTargetSideStates
    local state = states[key]
    if not state then
        state = {stable = nil, candidate = rawInside, candidateSince = now}
        states[key] = state
        return rawInside, true
    end
    if state.stable == nil then
        if rawInside ~= state.candidate then
            state.candidate = rawInside
            state.candidateSince = now
        end
        if now - (state.candidateSince or now) >= Q.CURSED_SHIP_CONFIRM_SECONDS then
            state.stable = rawInside
            return state.stable, false
        end
        return rawInside, true
    end
    if rawInside == state.stable then
        state.candidate = rawInside
        state.candidateSince = now
        return state.stable, false
    end
    if state.candidate ~= rawInside then
        state.candidate = rawInside
        state.candidateSince = now
    end
    if now - (state.candidateSince or now) >= Q.CURSED_SHIP_CONFIRM_SECONDS then
        state.stable = rawInside
        return state.stable, false
    end
    return state.stable, true
end

-- =========================================================
-- SEA 3 PORTAL ROUTER (Castle on the Sea / Floating Turtle / Hydra Island)
-- =========================================================
Q.ThirdSeaPortals = Q.ThirdSeaPortals or {}
local TP3 = Q.ThirdSeaPortals
TP3.cache = {}
TP3.deniedUntil = {}
TP3.status = "Idle"
TP3.lastDenialScan = 0
TP3.denialSeenUntil = 0

TP3.hubs = {
    ["Castle on the Sea"] = {
        center = Vector3.new(-5017.4, 314.8, -2823.0),
        portal = Vector3.new(-5092.0, 315.0, -3130.0),
        radius = 1450,
    },
    ["Floating Turtle"] = {
        center = Vector3.new(-13274.5, 531.8, -7579.2),
        portal = Vector3.new(-12471.2, 374.9, -7551.7),
        radius = 1,
    },
    ["Hydra Island"] = {
        center = Vector3.new(5228.9, 603.9, 345.0),
        portal = Vector3.new(5756.0, 610.0, -282.0),
        radius = 1,
    },
}

function TP3.lower(v) return string.lower(tostring(v or "")) end

function TP3.distXZ(a, b)
    local dx, dz = a.X - b.X, a.Z - b.Z
    return math.sqrt(dx * dx + dz * dz)
end

function TP3.classify(pos)
    if not World3 or not pos then return nil end
    if pos.X >= -6800 and pos.X <= -3900 and pos.Z >= -4750 and pos.Z <= -1650 then
        return "Castle on the Sea"
    end
    if pos.X >= -16000 and pos.X <= -9800 and pos.Z >= -11500 and pos.Z <= -4800 then
        return "Floating Turtle"
    end
    if pos.X >= 3500 and pos.X <= 7800 and pos.Z >= -2200 and pos.Z <= 2500 then
        return "Hydra Island"
    end
    return nil
end

function TP3.valueIsTrue(value)
    if value == true or value == 1 then return true end
    if type(value) == "string" then
        local s = TP3.lower(value)
        return s == "true" or s == "yes" or s == "1" or s == "unlocked" or s == "defeated"
    end
    return false
end

function TP3.readUnlockFlag()
    if _G.MinhHubThirdSeaPortalsUnlocked ~= nil then
        return _G.MinhHubThirdSeaPortalsUnlocked == true
    end
    local roots = {LocalPlayer}
    local data = LocalPlayer:FindFirstChild("Data")
    if data then roots[#roots + 1] = data end
    local positive, negative = false, false
    local function inspect(name, value)
        local n = TP3.lower(name):gsub("[^%w]", "")
        local relevant = (string.find(n, "ripindra", 1, true) ~= nil and
                (string.find(n, "defeat", 1, true) ~= nil or string.find(n, "kill", 1, true) ~= nil or string.find(n, "portal", 1, true) ~= nil))
            or string.find(n, "thirdseaportalunlocked", 1, true) ~= nil
            or string.find(n, "hydraportalunlocked", 1, true) ~= nil
            or string.find(n, "mansionportalunlocked", 1, true) ~= nil
        if not relevant then return end
        if TP3.valueIsTrue(value) then positive = true else negative = true end
    end
    for _, root in ipairs(roots) do
        local okA, attrs = pcall(function() return root:GetAttributes() end)
        if okA and type(attrs) == "table" then
            for name, value in pairs(attrs) do inspect(name, value) end
        end
        local okD, desc = pcall(function() return root:GetDescendants() end)
        if okD then
            for _, obj in ipairs(desc) do
                if obj:IsA("BoolValue") or obj:IsA("IntValue") or obj:IsA("NumberValue") or obj:IsA("StringValue") then
                    inspect(obj.Name, obj.Value)
                end
            end
        end
    end
    if positive then return true end
    if negative then return false end
    return nil
end

function TP3.noticeDenied()
    local now = tick()
    if now < (TP3.denialSeenUntil or 0) then return true end
    if now - (TP3.lastDenialScan or 0) < 2.5 then return false end
    TP3.lastDenialScan = now
    local pg = LocalPlayer:FindFirstChild("PlayerGui")
    if not pg then return false end
    local ok, descendants = pcall(function() return pg:GetDescendants() end)
    if not ok then return false end
    local scanned = 0
    for _, obj in ipairs(descendants) do
        if obj:IsA("TextLabel") or obj:IsA("TextButton") then
            scanned = scanned + 1
            if scanned > 1400 then break end
            local t = TP3.lower(obj.Text)
            if string.find(t, "cannot access this portal yet", 1, true)
                or string.find(t, "you must defeat rip_indra", 1, true)
                or string.find(t, "defeat rip indra to use", 1, true) then
                TP3.denialSeenUntil = now + 45
                TP3.status = "Portal khóa: yêu cầu hạ rip_indra trước"
                _G.MinhHubThirdSeaPortalStatus = TP3.status
                return true
            end
        end
    end
    return false
end

function TP3.portalPosition(obj)
    local ok, pos = pcall(function()
        if obj:IsA("BasePart") then return obj.Position end
        if obj:IsA("Model") then return obj:GetPivot().Position end
        if obj:IsA("Folder") then
            local part = obj:FindFirstChildWhichIsA("BasePart", true)
            return part and part.Position or nil
        end
        return nil
    end)
    return ok and pos or nil
end

function TP3.isExplicitlyLocked(obj)
    local function checkAttributes(inst)
        local ok, attrs = pcall(function() return inst:GetAttributes() end)
        if not ok or type(attrs) ~= "table" then return false end
        for key, value in pairs(attrs) do
            local k = TP3.lower(key):gsub("[^%w]", "")
            if (k == "locked" or k == "islocked" or k == "disabled" or k == "isdisabled") and value == true then return true end
            if (k == "open" or k == "isopen" or k == "unlocked" or k == "isenabled" or k == "active") and value == false then return true end
            if (k == "state" or k == "status") and type(value) == "string" then
                local v = TP3.lower(value)
                if string.find(v, "locked", 1, true) or string.find(v, "closed", 1, true) or string.find(v, "disabled", 1, true) then return true end
            end
        end
        return false
    end
    local node, depth = obj, 0
    while node and depth < 5 do
        if checkAttributes(node) then return true end
        local nm = TP3.lower(node.Name)
        if string.find(nm, "lockedportal", 1, true) or string.find(nm, "closedportal", 1, true) or string.find(nm, "disabledportal", 1, true) then
            return true
        end
        if node:IsA("BoolValue") then
            if (nm == "locked" or nm == "islocked" or nm == "disabled" or nm == "isdisabled") and node.Value == true then return true end
            if (nm == "open" or nm == "isopen" or nm == "unlocked" or nm == "isenabled" or nm == "active") and node.Value == false then return true end
        elseif node:IsA("StringValue") and (nm == "state" or nm == "status") then
            local v = TP3.lower(node.Value)
            if string.find(v, "locked", 1, true) or string.find(v, "closed", 1, true) or string.find(v, "disabled", 1, true) then return true end
        end
        node = node.Parent
        depth = depth + 1
    end
    return false
end

function TP3.looksActive(obj, trigger)
    if not obj or not obj.Parent or TP3.isExplicitlyLocked(obj) then return false end
    local activeFx, touchPart, visiblePart = false, false, false
    local function inspect(inst)
        if inst:IsA("ParticleEmitter") or inst:IsA("Beam") or inst:IsA("Trail")
            or inst:IsA("PointLight") or inst:IsA("SpotLight") or inst:IsA("SurfaceLight") then
            if inst.Enabled then activeFx = true end
        elseif inst:IsA("BasePart") then
            if inst.CanTouch then touchPart = true end
            if inst.Transparency < 0.99 or inst.Material == Enum.Material.Neon or inst.Material == Enum.Material.ForceField then
                visiblePart = true
            end
        end
    end
    inspect(obj)
    local ok, desc = pcall(function() return obj:GetDescendants() end)
    if ok then for _, inst in ipairs(desc) do inspect(inst) end end
    if trigger and trigger.Parent and trigger.CanTouch then touchPart = true end
    return (visiblePart and touchPart) or activeFx
end

function TP3.metadata(obj)
    local bits, node, depth = {}, obj, 0
    while node and depth < 4 do
        bits[#bits + 1] = tostring(node.Name)
        local ok, attrs = pcall(function() return node:GetAttributes() end)
        if ok and type(attrs) == "table" then
            for k, v in pairs(attrs) do
                if type(v) == "string" or type(v) == "boolean" then
                    bits[#bits + 1] = tostring(k) .. " " .. tostring(v)
                end
            end
        end
        if node.Name == "Map" then break end
        node, depth = node.Parent, depth + 1
    end
    return TP3.lower(table.concat(bits, " "))
end

function TP3.triggerPart(obj, pos)
    if not obj or not pos then return nil end
    if obj:IsA("BasePart") then return obj end
    local best, bestScore
    local ok, desc = pcall(function() return obj:GetDescendants() end)
    if not ok then return nil end
    for _, child in ipairs(desc) do
        if child:IsA("BasePart") then
            local dXZ = TP3.distXZ(child.Position, pos)
            local dY = math.abs(child.Position.Y - pos.Y)
            local widest = math.max(child.Size.X, child.Size.Z)
            local thinnest = math.min(child.Size.X, child.Size.Z)
            local isFlatPad = widest >= 4 and child.Size.Y <= math.max(3, thinnest * 0.45)
            local score = dXZ * 2 + dY * 0.18
                + (child.CanTouch and -24 or 22)
                + (child.Transparency >= 1 and 18 or 0)
                + (child.CanCollide and -3 or 0)
            if isFlatPad then score = score - 65 end
            if child.Size.Y > widest * 1.2 then score = score + 55 end
            if dXZ <= 35 and (not bestScore or score < bestScore) then
                best, bestScore = child, score
            end
        end
    end
    return best
end

function TP3.standPosition(portal)
    if not portal or not portal.position then return nil end
    local anchor = portal.position
    local obj = portal.instance
    local parts = {}
    if obj and obj.Parent then
        if obj:IsA("BasePart") then
            parts[#parts + 1] = obj
        else
            local ok, desc = pcall(function() return obj:GetDescendants() end)
            if ok then
                for _, child in ipairs(desc) do
                    if child:IsA("BasePart") then parts[#parts + 1] = child end
                end
            end
        end
    end
    local best, bestScore
    for _, part in ipairs(parts) do
        local dXZ = TP3.distXZ(part.Position, anchor)
        local widest = math.max(part.Size.X, part.Size.Z)
        local thinnest = math.min(part.Size.X, part.Size.Z)
        local flatPad = widest >= 4 and part.Size.Y <= math.max(3, thinnest * 0.45)
        if flatPad and dXZ <= 28 and math.abs(part.Position.Y - anchor.Y) <= 120 then
            local score = part.Position.Y + dXZ * 0.06 + (part.CanTouch and -1.0 or 0)
            if not bestScore or score < bestScore then best, bestScore = part, score end
        end
    end
    if best then
        return Vector3.new(best.Position.X, best.Position.Y + best.Size.Y * 0.5 + 2.0, best.Position.Z)
    end
    local trigger = portal.trigger
    if trigger and trigger.Parent then
        local widest = math.max(trigger.Size.X, trigger.Size.Z)
        if trigger.Size.Y >= 8 and trigger.Size.Y > widest * 1.2 then
            return Vector3.new(trigger.Position.X, trigger.Position.Y - trigger.Size.Y * 0.5 + 2.0, trigger.Position.Z)
        end
    end
    return Vector3.new(anchor.X, anchor.Y + 2.0, anchor.Z)
end

function TP3.collectPortals(islandName, forceRefresh)
    local now = tick()
    local cache = TP3.cache[islandName]
    if not forceRefresh and cache and now - (cache.at or 0) < 2.0 then
        local valid = true
        for _, c in ipairs(cache.items) do
            if not c.instance or not c.instance.Parent
                or TP3.isExplicitlyLocked(c.instance)
                or not TP3.looksActive(c.instance, c.trigger) then
                valid = false
                break
            end
        end
        if valid then return cache.items end
    end
    local info = TP3.hubs[islandName]
    if not info then return {} end
    if TP3.noticeDenied() then
        TP3.cache[islandName] = {at = now, items = {}}
        return {}
    end
    if TP3.readUnlockFlag() == false then
        TP3.status = "Portal chưa mở (chưa hạ rip_indra) — bay đường thường"
        _G.MinhHubThirdSeaPortalStatus = TP3.status
        TP3.cache[islandName] = {at = now, items = {}}
        return {}
    end
    local map = workspace:FindFirstChild("Map")
    if not map then return {} end
    local found = {}
    local ok, desc = pcall(function() return map:GetDescendants() end)
    if not ok then return {} end
    for _, obj in ipairs(desc) do
        local allowedClass = obj:IsA("BasePart") or obj:IsA("Model") or obj:IsA("Folder")
        local nm = TP3.lower(obj.Name)
        local namedPortal = string.find(nm, "portal", 1, true) ~= nil or string.find(nm, "teleport", 1, true) ~= nil
        if allowedClass and namedPortal then
            local pos = TP3.portalPosition(obj)
            if pos and TP3.distXZ(pos, info.portal) <= (islandName == "Castle on the Sea" and 520 or 330)
                and math.abs(pos.Y - info.portal.Y) <= 520 then
                local trigger = TP3.triggerPart(obj, pos)
                if TP3.looksActive(obj, trigger) then
                    local existing
                    for _, c in ipairs(found) do
                        if (c.position - pos).Magnitude <= 12 then existing = c break end
                    end
                    if existing then
                        existing.meta = existing.meta .. " " .. TP3.metadata(obj)
                    else
                        found[#found + 1] = {instance = obj, trigger = trigger, position = pos, meta = TP3.metadata(obj)}
                    end
                end
            end
        end
    end
    TP3.cache[islandName] = {at = now, items = found}
    TP3.status = (#found == 0) and ("Chưa xác minh portal hoạt động tại " .. islandName)
        or ("Đã quét thấy " .. #found .. " portal tại " .. islandName)
    _G.MinhHubThirdSeaPortalStatus = TP3.status
    return found
end

function TP3.pickCastlePortal(targetIsland)
    local portals = TP3.collectPortals("Castle on the Sea", false)
    if #portals == 0 then return nil end
    local target = TP3.lower(targetIsland)
    for _, p in ipairs(portals) do
        if target == "hydra island" and string.find(p.meta, "hydra", 1, true) then return p end
        if target == "floating turtle" and (string.find(p.meta, "mansion", 1, true)
            or string.find(p.meta, "turtle", 1, true)) then return p end
    end
    if #portals < 3 then return nil end
    table.sort(portals, function(a, b) return a.position.X < b.position.X end)
    if target == "floating turtle" then return portals[2] end
    if target == "hydra island" then return portals[#portals] end
    return nil
end

function TP3.findEntry(fromIsland, targetIsland, forceRefresh)
    if fromIsland == "Castle on the Sea" then
        return TP3.pickCastlePortal(targetIsland)
    end
    if fromIsland ~= "Floating Turtle" and fromIsland ~= "Hydra Island" then return nil end
    local items = TP3.collectPortals(fromIsland, forceRefresh == true)
    if #items == 0 then return nil end
    local best, bestScore
    local anchor = TP3.hubs[fromIsland].portal
    for _, item in ipairs(items) do
        local score = TP3.distXZ(item.position, anchor)
        if not bestScore or score < bestScore then best, bestScore = item, score end
    end
    return best
end

function TP3.buildRoute(fromIsland, targetIsland)
    if not fromIsland or not targetIsland or fromIsland == targetIsland then return nil end
    if fromIsland == "Castle on the Sea" then return {targetIsland} end
    if targetIsland == "Castle on the Sea" then return {"Castle on the Sea"} end
    return {"Castle on the Sea", targetIsland}
end

function TP3.makePlan(fromPos, targetPos)
    if not World3 or _G.__MHThirdSeaPortalBypass then return nil end
    local fromIsland = TP3.classify(fromPos)
    local targetIsland = TP3.classify(targetPos)
    if not fromIsland or not targetIsland or fromIsland == targetIsland then return nil end
    local route = TP3.buildRoute(fromIsland, targetIsland)
    if not route then return nil end
    local entries = {}
    local current = fromIsland
    for index, nextIsland in ipairs(route) do
        local edgeKey = current .. ">" .. nextIsland
        local entry
        if tick() >= (TP3.deniedUntil[edgeKey] or 0) then
            entry = TP3.findEntry(current, nextIsland, false)
        end
        if index == 1 and not entry then
            TP3.status = "Chưa xác minh cổng " .. current .. " → " .. nextIsland .. "; bay thường"
            _G.MinhHubThirdSeaPortalStatus = TP3.status
            return nil
        end
        entries[#entries + 1] = {from = current, target = nextIsland, portal = entry}
        current = nextIsland
    end
    if current ~= targetIsland or #entries == 0 then return nil end
    return {from = fromIsland, target = targetIsland, route = route, entries = entries}
end

function TP3.getRoot(fallback)
    local char = LocalPlayer and LocalPlayer.Character
    local root = char and char:FindFirstChild("HumanoidRootPart")
    if root and root.Parent then return root end
    return fallback and fallback.Parent and fallback or nil
end

function TP3.moveRootTo(targetPos, speed, active)
    local started = tick()
    local root = TP3.getRoot(nil)
    if not root then return false end
    local spd = math.clamp(tonumber(speed) or 190, 70, 360)
    while tick() - started < 85 do
        if active and not active() then return false end
        root = TP3.getRoot(root)
        if not root then return false end
        local delta = targetPos - root.Position
        local dist = delta.Magnitude
        if dist <= 3 then
            root.AssemblyLinearVelocity = Vector3.zero
            root.AssemblyAngularVelocity = Vector3.zero
            return true
        end
        local dt = math.min(RunService.Heartbeat:Wait(), 0.1)
        if active and not active() then return false end
        root = TP3.getRoot(root)
        if not root then return false end
        delta = targetPos - root.Position
        dist = delta.Magnitude
        if dist <= 3 then return true end
        local step = math.min(dist, spd * dt)
        local nextPos = root.Position + delta.Unit * step
        local flat = Vector3.new(delta.X, 0, delta.Z)
        local look = flat.Magnitude > 0.05 and (nextPos + flat.Unit) or (nextPos + root.CFrame.LookVector)
        root.CFrame = CFrame.new(nextPos, look)
        root.AssemblyLinearVelocity = Vector3.zero
        root.AssemblyAngularVelocity = Vector3.zero
        local character = root.Parent
        if character then
            for _, part in ipairs(character:GetChildren()) do
                if part:IsA("BasePart") and part.CanCollide then part.CanCollide = false end
            end
        end
    end
    return false
end

function TP3.touchPortal(portal, standPos)
    local root = TP3.getRoot(nil)
    local part = portal and portal.trigger
    if not root or not part or not part.Parent then return false end
    local safePos = standPos or TP3.standPosition(portal)
    if not safePos then return false end
    root.CFrame = CFrame.new(safePos)
    root.AssemblyLinearVelocity = Vector3.zero
    root.AssemblyAngularVelocity = Vector3.zero
    if typeof(firetouchinterest) == "function" then
        pcall(function() firetouchinterest(root, part, 0) end)
        task.wait(0.12)
        pcall(function() firetouchinterest(root, part, 1) end)
    end
    return true
end

function TP3.execute(initialRoot, goalCF, speed, active, plan)
    if not plan or not goalCF or type(plan.entries) ~= "table" then return false end
    for _, hop in ipairs(plan.entries) do
        if active and not active() then return false end
        local root = TP3.getRoot(initialRoot)
        if not root then return false end
        local here = TP3.classify(root.Position)
        if here == hop.target then
            -- đã tới đảo đích của chặng này
        elseif here ~= hop.from then
            TP3.status = "Vị trí đổi giữa hành trình; hủy tuyến portal"
            _G.MinhHubThirdSeaPortalStatus = TP3.status
            return false
        else
            local portal = hop.portal
            local usable = portal and portal.instance and portal.instance.Parent
                and not TP3.isExplicitlyLocked(portal.instance)
                and TP3.looksActive(portal.instance, portal.trigger)
            if not usable then portal = TP3.findEntry(hop.from, hop.target, true) end
            if not portal then
                TP3.status = "Không thấy cổng " .. hop.from .. " → " .. hop.target .. "; bay thường"
                _G.MinhHubThirdSeaPortalStatus = TP3.status
                if hop.from == plan.from then return false end
                return TP3.moveRootTo(goalCF.Position, speed, active)
            end
            TP3.status = "Đang vào " .. hop.from .. " → " .. hop.target
            _G.MinhHubThirdSeaPortalStatus = TP3.status
            local standPos = TP3.standPosition(portal)
            if not standPos then return false end
            if not TP3.moveRootTo(standPos, speed, active) then return false end
            if active and not active() then return false end
            if not TP3.touchPortal(portal, standPos) then return false end

            local deadline = tick() + 15
            local arrivedIsland
            local retouches, lastTouchAt = 0, tick()
            while tick() < deadline do
                if active and not active() then return false end
                local r = TP3.getRoot(initialRoot)
                if not r then return false end
                local nowIsland = TP3.classify(r.Position)
                if nowIsland == hop.from and retouches < 4 and tick() - lastTouchAt >= 2 then
                    retouches = retouches + 1
                    lastTouchAt = tick()
                    pcall(TP3.touchPortal, portal, standPos)
                end
                if nowIsland == hop.target then arrivedIsland = nowIsland break end
                if nowIsland and nowIsland ~= hop.from and nowIsland ~= hop.target then break end
                task.wait(0.12)
            end
            if arrivedIsland ~= hop.target then
                TP3.deniedUntil[hop.from .. ">" .. hop.target] = tick() + 30
                TP3.status = "Portal không xác nhận chuyển đảo; thử lại sau"
                _G.MinhHubThirdSeaPortalStatus = TP3.status
                TP3.cache = {}
                return false
            end
            TP3.cache = {}
            TP3.status = "Đã qua portal: " .. hop.target
            _G.MinhHubThirdSeaPortalStatus = TP3.status
        end
    end
    if active and not active() then return false end
    local finalRoot = TP3.getRoot(initialRoot)
    if not finalRoot then return false end
    if TP3.classify(finalRoot.Position) ~= plan.target then return false end
    local reached = TP3.moveRootTo(goalCF.Position, speed, active)
    finalRoot = TP3.getRoot(initialRoot)
    if reached and finalRoot then
        finalRoot.CFrame = goalCF
        finalRoot.AssemblyLinearVelocity = Vector3.zero
        finalRoot.AssemblyAngularVelocity = Vector3.zero
    end
    return reached
end

-- =========================================================
-- SEA 2: TRANSIT THUYỀN MA (dùng chung cho Raid)
-- =========================================================
function Q.enterIfNeeded(hrp, pos, sourceKey, targetName)
    if not hrp or not pos then return false end
    if not World2 then return false end

    local shipEntrance = Vector3.new(923.21252441406, 126.9760055542, 32852.83203125)
    local graveyardExitRemote = Vector3.new(-6508.5581054688, 5000.034996032715, -132.83953857422)
    local graveyardExitAnchor = Vector3.new(-6500.94, 87.60, -123.19)
    local shipExitAnchor = Vector3.new(922.90, 128.40, 32841.96)

    local forceShipTarget = string.find(string.lower(tostring(targetName or "")), "cursed captain", 1, true) ~= nil
    local targetInShip, targetSidePending = Q.getStableCursedShipTargetSide(pos, sourceKey, forceShipTarget)
    local playerInShip = Q.isCursedShipPosition(hrp.Position)
    Q.CursedShipTransit = Q.CursedShipTransit or {phase = "idle", direction = nil, nextAttemptAt = 0, attempts = 0}
    local transit = Q.CursedShipTransit

    if targetSidePending then
        transit.phase = "confirming-target-side"
        return true
    end
    if targetInShip == playerInShip then
        transit.phase = playerInShip and "inside" or "outside"
        transit.direction = nil
        transit.nextAttemptAt = 0
        transit.attempts = 0
        return false
    end

    local direction = targetInShip and "enter" or "exit"
    local now = tick()
    if now < (transit.nextAttemptAt or 0) then return true end
    if transit.direction ~= direction then
        transit.direction = direction
        transit.attempts = 0
    end
    transit.phase = direction == "enter" and "entering" or "exiting"
    transit.nextAttemptAt = now + 5

    local commF = getCommF()
    if not commF then
        transit.nextAttemptAt = now + 1.5
        return true
    end

    if direction == "enter" then
        local liveRoot = getPlayerRoot()
        if not liveRoot then transit.nextAttemptAt = tick() + 1 return true end
        if (liveRoot.Position - graveyardExitAnchor).Magnitude > 85 then
            transit.phase = "flying-to-graveyard-gate"
            local okFly = pcall(function()
                flyTo(CFrame.new(graveyardExitAnchor + Vector3.new(0, 5, 0)), math.max(flySpeed, 220), function()
                    return getPlayerRoot() ~= nil
                end)
            end)
            local afterRoot = getPlayerRoot()
            if not okFly or not afterRoot or (afterRoot.Position - graveyardExitAnchor).Magnitude > 130 then
                transit.attempts = (transit.attempts or 0) + 1
                transit.nextAttemptAt = tick() + 1.5
                return true
            end
            task.wait(0.35)
        end
    else
        local liveRoot = getPlayerRoot()
        if not liveRoot then transit.nextAttemptAt = tick() + 1 return true end
        if (liveRoot.Position - shipExitAnchor).Magnitude > 25 then
            transit.phase = "flying-to-ship-exit"
            local okFly = pcall(function()
                flyTo(CFrame.new(shipExitAnchor), math.max(flySpeed, 220), function()
                    return getPlayerRoot() ~= nil
                end)
            end)
            local afterRoot = getPlayerRoot()
            if not okFly or not afterRoot or (afterRoot.Position - shipExitAnchor).Magnitude > 40 then
                transit.attempts = (transit.attempts or 0) + 1
                transit.nextAttemptAt = tick() + 1.5
                return true
            end
            task.wait(0.35)
        end
    end

    local requestedEntrance = targetInShip and shipEntrance or graveyardExitRemote
    local okEntrance = pcall(function()
        commF:InvokeServer("requestEntrance", requestedEntrance)
    end)
    if not okEntrance then
        transit.attempts = (transit.attempts or 0) + 1
        transit.nextAttemptAt = tick() + math.min(6, 1.5 + transit.attempts * 1.25)
        return true
    end

    local reached = false
    for _ = 1, 10 do
        task.wait(0.15)
        local r = getPlayerRoot()
        if r and Q.isCursedShipPosition(r.Position) == targetInShip then reached = true break end
    end
    if reached then
        transit.phase = targetInShip and "inside" or "outside"
        transit.direction = nil
        transit.attempts = 0
        transit.nextAttemptAt = tick() + 0.75
    else
        transit.attempts = (transit.attempts or 0) + 1
        transit.phase = "retry-" .. direction
        transit.nextAttemptAt = tick() + math.min(6, 1.5 + transit.attempts * 1.25)
    end
    return true
end

-- =========================================================
-- VŨ KHÍ
-- =========================================================
local function isMatchingWeaponType(tool, targetType)
    if not tool or not tool:IsA("Tool") then return false end
    local target = string.lower(tostring(targetType or "Melee"))
    local name = string.lower(tool.Name)
    local tip = ""
    pcall(function() tip = string.lower(tostring(tool.ToolTip or "")) end)
    local attr = tool:GetAttribute("ToolTipType") or tool:GetAttribute("Type")
    if attr ~= nil then tip = string.lower(tostring(attr)) end
    local value = tool:FindFirstChild("ToolTipType")
    if value and value:IsA("StringValue") then tip = string.lower(value.Value) end

    if target == "melee" then
        if tip == "melee" then return true end
        local keys = {"combat", "black leg", "electro", "fishman karate", "dragon claw", "superhuman", "death step", "sharkman karate", "electric claw", "dragon talon", "godhuman", "sanguine art"}
        for _, key in ipairs(keys) do if string.find(name, key, 1, true) then return true end end
        return false
    elseif target == "sword" then
        if tip == "sword" then return true end
        local keys = {"katana", "saber", "cutlass", "sword", "yoru", "pole", "pipe", "trident", "scythe", "dagger", "bisento", "soul cane", "fox lamp", "cursed dual", "true triple", "hallow", "warden", "tushita", "yama", "shisui", "spikey trident", "dark blade"}
        for _, key in ipairs(keys) do if string.find(name, key, 1, true) then return true end end
        return false
    elseif target == "blox fruit" or target == "fruit" then
        if tip == "blox fruit" or tip == "fruit" then return true end
        if tool:FindFirstChild("Fruit") ~= nil or tool:GetAttribute("Fruit") ~= nil or tool:GetAttribute("OriginalName") ~= nil then return true end
        if tip ~= "" and tip ~= "blox fruit" then return false end
        if string.find(name, "%-") or string.find(name, "fruit", 1, true) then return true end
        return false
    elseif target == "gun" then
        if tip == "gun" then return true end
        if tool:FindFirstChild("RemoteFunctionShoot") or tool:FindFirstChild("RemoteEventShootGun") then return true end
        if tip ~= "" then return false end
        local keys = {"flintlock", "musket", "slingshot", "bazooka", "cannon", "rifle", "blaster", "kabucha", "dragonstorm", "guitar", "bow", "acidum", "hellfire", "revolver", "pistol"}
        for _, key in ipairs(keys) do if string.find(name, key, 1, true) then return true end end
        return false
    end
    return false
end

equipSelectedWeapon = function(weaponName)
    local targetW = tostring(weaponName or selectedWeapon or "Melee")
    if targetW ~= "Melee" and targetW ~= "Sword" and targetW ~= "Blox Fruit" and targetW ~= "Gun" then targetW = "Melee" end
    selectedWeapon, _G.SelectWeapon = targetW, targetW

    local character = LocalPlayer.Character
    local backpack = LocalPlayer:FindFirstChild("Backpack")
    local humanoid = character and character:FindFirstChildOfClass("Humanoid")
    if not character or not backpack or not humanoid or humanoid.Health <= 0 then return false end

    local currentTool = character:FindFirstChildOfClass("Tool")
    if currentTool and isMatchingWeaponType(currentTool, targetW) then return true end

    for _, tool in ipairs(backpack:GetChildren()) do
        if tool:IsA("Tool") and isMatchingWeaponType(tool, targetW) then
            pcall(function() humanoid:EquipTool(tool) end)
            task.wait(0.1)
            if character:FindFirstChildOfClass("Tool") == tool then return true end
            pcall(function() tool.Parent = character end)
            task.wait(0.1)
            if character:FindFirstChildOfClass("Tool") == tool then return true end
        end
    end
    return false
end
_G.EquipWeapon = equipSelectedWeapon

-- =========================================================
-- RAID
-- =========================================================
do
-- =========================================================
-- RAID MODULE v3 (viết lại): Mua chip -> Start -> Farm -> Kill Aura
-- Giữ nguyên tên biến/hàm mà phần còn lại của script đang dùng.
-- Nguyên tắc: mỗi giai đoạn có điều kiện vào/ra rõ ràng, có cooldown tăng dần
-- khi thất bại, có session token để hủy sạch, không bao giờ mua/start khi đang ở trong Raid.
-- =========================================================
local RAID_CHIP_SERVER_NAMES = {
    ["Flame"]   = {"Flame"},
    ["Ice"]     = {"Ice"},
    ["Quake"]   = {"Quake"},
    ["Light"]   = {"Light"},
    ["Dark"]    = {"Dark"},
    ["Spider"]  = {"String", "Spider"},
    ["Magma"]   = {"Magma"},
    ["Buddha"]  = {"Human: Buddha", "Buddha"},
    ["Sand"]    = {"Sand"},
    ["Dough"]   = {"Dough"},
    ["Phoenix"] = {"Bird: Phoenix", "Phoenix"},
}

RAID_FIXED = {
    debug = false,
    buyCooldown = 10,
    startCooldown = 8,
    arrivalDistance = 7,
    detectorWaitTimeout = 12,
    clickRetries = 2,
    lockHeight = 22,
    session = 0,
    running = false,
    starting = false,
    buying = false,
    actionBusy = false,
    actionKind = nil,
    farmWorkerActive = false,
    nextFarmAt = 0,
    coordinatorState = "Idle",
    awaitingExit = false,
    exitDeadline = nil,
    flying = false,
    flightToken = 0,
    nextBuyAt = 0,
    nextStartAt = 0,
    buyFailStreak = 0,
    startFailStreak = 0,
    currentIsland = 0,
    lastStatus = "Idle",
    activeReason = nil,
    killAuraActive = false,
    killAuraRadius = 200,
    killAuraMaxTargets = 15,
    auraConnection = nil,
    auraHoldCF = nil,
    auraIsland = 0,
    auraGroundY = 0,
    baseReady = false,
    baseIslands = {},
    entered = false,
    mapRadius = 1450,
    flightTween = nil,
    lockConnection = nil,
    lockEnemy = nil,
    noclipConnection = nil,
    noclipEnabled = false,
    holdConnection = nil,
    holdCF = nil,
    finalIsland = 5,
    completed = false,
    activeSince = nil,
    wasActive = false,
    _nextActionAt = 0,
    _startVerifyUntil = nil,
}
_G.MHRaidFixed = RAID_FIXED

function RAID_FIXED.height()
    return math.clamp(tonumber(RAID_FIXED.lockHeight) or 22, 0, 100)
end

raidFarmEnabled = function() return (autoRaidEnabled or _G.Dungeon) and true or false end
local function raidStartEnabled() return (autoStartRaidEnabled or _G.StartRaid == true) and true or false end
local function raidBuyEnabled() return (autoBuyChipEnabled or _G.AutoBuyChip == true) and true or false end

local function raidLog(...)
    if RAID_FIXED.debug then print("[RaidFix]", ...) end
end

local function setStatus(msg)
    if msg and msg ~= "" then RAID_FIXED.lastStatus = msg end
end

-- ---------- Noclip / giữ vị trí ----------
function setRaidNoclip(state)
    RAID_FIXED.noclipEnabled = state == true
    if state then
        if RAID_FIXED.noclipConnection then return end
        RAID_FIXED.noclipConnection = RunService.Stepped:Connect(function()
            if not RAID_FIXED.noclipEnabled then return end
            local character = LocalPlayer.Character
            if not character then return end
            local root0 = character:FindFirstChild("HumanoidRootPart")
            if root0 and not root0:FindFirstChild("BananaAntiFall") then
                local bv = Instance.new("BodyVelocity")
                bv.Name = "BananaAntiFall"
                bv.Velocity = Vector3.zero
                bv.MaxForce = Vector3.new(1e6, 1e6, 1e6)
                bv.Parent = root0
            end
            for _, part in ipairs(character:GetDescendants()) do
                if part:IsA("BasePart") then part.CanCollide = false end
            end
        end)
    else
        pcall(function()
            local root0 = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
            local bv = root0 and root0:FindFirstChild("BananaAntiFall")
            if bv then bv:Destroy() end
        end)
        if RAID_FIXED.noclipConnection then
            pcall(function() RAID_FIXED.noclipConnection:Disconnect() end)
            RAID_FIXED.noclipConnection = nil
        end
    end
end

function restoreCharacterCollision()
    local character = LocalPlayer.Character
    if not character then return end
    for _, part in ipairs(character:GetDescendants()) do
        if part:IsA("BasePart") and (part.Name == "HumanoidRootPart" or part.CanCollide == false) then
            pcall(function() part.CanCollide = true end)
        end
    end
end

function setRaidHold(cf)
    RAID_FIXED.holdCF = cf
    if cf then
        if RAID_FIXED.holdConnection then return end
        RAID_FIXED.holdConnection = RunService.Heartbeat:Connect(function()
            local c = RAID_FIXED.holdCF
            local hrp = getPlayerRoot()
            if c and hrp then
                hrp.CFrame = c
                hrp.AssemblyLinearVelocity = Vector3.zero
                hrp.AssemblyAngularVelocity = Vector3.zero
            end
        end)
    elseif RAID_FIXED.holdConnection then
        pcall(function() RAID_FIXED.holdConnection:Disconnect() end)
        RAID_FIXED.holdConnection = nil
    end
end

-- ---------- Chip / công cụ ----------
local function hasSpecialMicrochip()
    local function scan(container)
        if not container then return false end
        if container:FindFirstChild("Special Microchip") then return true end
        for _, tool in ipairs(container:GetChildren()) do
            if tool:IsA("Tool") and string.find(string.lower(tool.Name), "microchip", 1, true) then return true end
        end
        return false
    end
    return scan(LocalPlayer:FindFirstChild("Backpack")) or scan(LocalPlayer.Character)
end

local function unequipRaidTools()
    pcall(function()
        local character = LocalPlayer.Character
        local humanoid = character and character:FindFirstChildOfClass("Humanoid")
        if humanoid then humanoid:UnequipTools() end
    end)
end

-- ---------- Phòng chờ ----------
local function getRaidRoomTarget()
    if World2 then
        return CFrame.new(-6438.73535, 250.645355, -4501.50684)
    elseif World3 then
        return CFrame.new(-5017.40869, 314.844055, -2823.0127)
    end
    return nil
end

-- ---------- Đọc trạng thái Raid ----------
local function getRaidTimer()
    local pg = LocalPlayer:FindFirstChild("PlayerGui")
    local main = pg and pg:FindFirstChild("Main")
    return main and main:FindFirstChild("Timer")
end

local function getRaidLocations()
    local worldOrigin = workspace:FindFirstChild("_WorldOrigin")
    if not worldOrigin then return nil end
    return worldOrigin:FindFirstChild("Locations") or worldOrigin:FindFirstChild("Locations", true)
end

local function getRaidIsland(index)
    local locations = getRaidLocations()
    if not locations then return nil end
    local name = "Island " .. tostring(index)
    return locations:FindFirstChild(name) or locations:FindFirstChild(name, true)
end

local function getPivotPosition(obj)
    if not obj then return nil end
    local ok, cf = pcall(function()
        if obj:IsA("BasePart") then return obj.CFrame end
        return obj:GetPivot()
    end)
    return ok and cf or nil
end

-- Snapshot các "Island N" có sẵn lúc chưa Raid để không nhầm là đảo Raid.
local islandCache = {at = 0, list = {}}

local function refreshBaseline(timerOn)
    local loc = getRaidLocations()
    if not loc then return end
    for i = 1, 8 do
        local base = RAID_FIXED.baseIslands[i]
        if base and not base.Parent then
            RAID_FIXED.baseIslands[i] = nil
            islandCache.at = 0
        end
    end
    if not RAID_FIXED.baseReady and not timerOn and not RAID_FIXED.wasActive then
        for i = 1, 8 do
            RAID_FIXED.baseIslands[i] = loc:FindFirstChild("Island " .. i, true)
        end
        RAID_FIXED.baseReady = true
        islandCache.at = 0
    end
end

-- Danh sách đảo Raid thật (không phải baseline), cache 0.25s để đỡ tốn FindFirstChild đệ quy.
local function getRealIslands()
    local now = tick()
    if now - islandCache.at < 0.25 then return islandCache.list end
    local list = {}
    for i = 1, 8 do
        local inst = getRaidIsland(i)
        if inst and RAID_FIXED.baseIslands[i] ~= inst then
            local cf = getPivotPosition(inst)
            if cf then list[#list + 1] = {index = i, inst = inst, pos = cf.Position} end
        end
    end
    islandCache.at = now
    islandCache.list = list
    return list
end

local function getIslandPos(index)
    for _, it in ipairs(getRealIslands()) do
        if it.index == index then return it.pos end
    end
    return nil
end

-- Khoảng cách NGANG (X/Z) tới đảo Raid gần nhất.
local function getRaidMapDistance()
    local hrp = getPlayerRoot()
    if not hrp then return math.huge, nil end
    local best, bestIdx = math.huge, nil
    for _, it in ipairs(getRealIslands()) do
        local dx = hrp.Position.X - it.pos.X
        local dz = hrp.Position.Z - it.pos.Z
        local dy = math.abs(hrp.Position.Y - it.pos.Y)
        local d = math.sqrt(dx * dx + dz * dz)
        if dy <= 2200 and d < best then best, bestIdx = d, it.index end
    end
    return best, bestIdx
end

local function isInRaidMap()
    local d, idx = getRaidMapDistance()
    return d <= (tonumber(RAID_FIXED.mapRadius) or 1450), d, idx
end

isRaidActive = function()
    local ok, active = pcall(function()
        local timer = getRaidTimer()
        local timerOn = timer ~= nil and timer.Visible == true
        refreshBaseline(timerOn)
        local inMap, _, mapIdx = isInRaidMap()

        -- Raid đã hoàn thành: không coi là "đang chạy" cho tới khi rời map hoặc có Raid mới (Timer bật lại).
        if RAID_FIXED.completed then
            if timerOn then
                RAID_FIXED.completed = false
                RAID_FIXED.awaitingExit = false
                RAID_FIXED.entered = false
                RAID_FIXED.activeSince = nil
                RAID_FIXED.currentIsland = 0
            elseif not inMap then
                RAID_FIXED.completed = false
            else
                RAID_FIXED.activeReason = nil
                return false
            end
        end

        if timerOn then
            RAID_FIXED.activeReason = "Timer"
            RAID_FIXED.wasActive = true
            return true
        end

        local islands = getRealIslands()
        if #islands > 0 then
            if inMap then
                RAID_FIXED.activeReason = "Island " .. tostring(mapIdx or "?")
                RAID_FIXED.wasActive = true
                return true
            end
            -- Có đảo mới nhưng mình chưa tới: cần thấy quái gần đảo mới tính là Raid thật.
            local ef = workspace:FindFirstChild("Enemies")
            if ef then
                for _, m in ipairs(ef:GetChildren()) do
                    local mh = m:FindFirstChild("HumanoidRootPart")
                    if mh then
                        for _, it in ipairs(islands) do
                            if (mh.Position - it.pos).Magnitude <= 650 then
                                RAID_FIXED.activeReason = "Island " .. it.index .. " (quái)"
                                RAID_FIXED.wasActive = true
                                return true
                            end
                        end
                    end
                end
            end
        end

        RAID_FIXED.activeReason = nil
        RAID_FIXED.activeSince = nil
        RAID_FIXED.entered = false
        if RAID_FIXED.wasActive then
            -- Raid vừa kết thúc: reset baseline và cooldown để chu kỳ mới chạy ngay.
            RAID_FIXED.wasActive = false
            RAID_FIXED.baseIslands = {}
            RAID_FIXED.baseReady = false
            RAID_FIXED.nextStartAt = 0
            RAID_FIXED.nextBuyAt = 0
            islandCache.at = 0
        end
        return false
    end)
    return ok and active == true
end

local function detectRaidEntry()
    if isRaidActive() then return true, RAID_FIXED.activeReason or "RaidActive" end
    local inMap, _, idx = isInRaidMap()
    if inMap then
        RAID_FIXED.activeReason = "Island " .. tostring(idx or "?")
        RAID_FIXED.wasActive = true
        return true, RAID_FIXED.activeReason
    end
    -- Vừa Start xong và đã bị đưa đi xa phòng chờ -> coi như đang vào Raid.
    if (tonumber(RAID_FIXED._startVerifyUntil) or 0) > tick() then
        local root, lobby = getPlayerRoot(), getRaidRoomTarget()
        if root and lobby and (root.Position - lobby.Position).Magnitude > 1100 then
            RAID_FIXED.activeReason = "PendingRaidTeleport"
            return true, RAID_FIXED.activeReason
        end
    end
    return false, "NotInRaid"
end

-- Chỉ cho phép bay đi farm khi nhân vật THỰC SỰ đã ở trong map Raid.
local function playerInsideRaid()
    local root = getPlayerRoot()
    if not root then return false end
    local lobby = getRaidRoomTarget()
    local nearLobby = lobby ~= nil and (root.Position - lobby.Position).Magnitude < 700
    if nearLobby then return false end
    for _, it in ipairs(getRealIslands()) do
        if (it.pos - root.Position).Magnitude <= 1500 then return true end
    end
    local timer = getRaidTimer()
    if timer and timer.Visible == true and lobby and (root.Position - lobby.Position).Magnitude > 1500 then
        return true
    end
    return false
end

-- ---------- Bay ----------
function cancelRaidFlight()
    RAID_FIXED.flightToken += 1
    RAID_FIXED.flying = false
    if RAID_FIXED.flightTween then
        pcall(function() RAID_FIXED.flightTween:Cancel() end)
        RAID_FIXED.flightTween = nil
    end
    local hrp = getPlayerRoot()
    if hrp then
        hrp.AssemblyLinearVelocity = Vector3.zero
        hrp.AssemblyAngularVelocity = Vector3.zero
    end
end

local function raidFlyTo(targetCFrame, speed, keepGoing)
    local hrp = getPlayerRoot()
    if not hrp then return false end

    -- Sea 2: qua cổng Thuyền Ma nếu đích nằm bên kia.
    if World2 and Q.enterIfNeeded then
        local targetInShip = Q.isCursedShipPosition(targetCFrame.Position)
        local deadline = tick() + 45
        while tick() < deadline do
            if keepGoing and not keepGoing() then return false end
            local root = getPlayerRoot()
            if not root then return false end
            if Q.isCursedShipPosition(root.Position) == targetInShip then break end
            local okT, busy = pcall(Q.enterIfNeeded, root, targetCFrame.Position, "raid")
            if not okT then
                setStatus("Lỗi khi qua cổng Thuyền Ma: " .. tostring(busy))
                return false
            end
            if not busy then break end
            task.wait(0.3)
        end
        hrp = getPlayerRoot()
        if not hrp then return false end
        if Q.isCursedShipPosition(hrp.Position) ~= targetInShip then
            setStatus("Chưa qua được cổng Thuyền Ma; tạm dừng bay Raid")
            return false
        end
    end

    local spd = math.clamp(tonumber(speed or flySpeed) or 190, 60, 350)
    setRaidNoclip(true)
    setRaidHold(nil)
    if RAID_FIXED.flightTween then
        pcall(function() RAID_FIXED.flightTween:Cancel() end)
        RAID_FIXED.flightTween = nil
    end

    RAID_FIXED.flightToken += 1
    local myToken = RAID_FIXED.flightToken
    RAID_FIXED.flying = true

    local distance = (hrp.Position - targetCFrame.Position).Magnitude
    if distance <= RAID_FIXED.arrivalDistance then
        hrp.CFrame = targetCFrame
        hrp.AssemblyLinearVelocity = Vector3.zero
        hrp.AssemblyAngularVelocity = Vector3.zero
        RAID_FIXED.flying = false
        return true
    end

    local duration = math.max(0.12, distance / spd)
    local tween = TweenService_:Create(hrp, TweenInfo.new(duration, Enum.EasingStyle.Linear), {CFrame = targetCFrame})
    RAID_FIXED.flightTween = tween
    tween:Play()
    local deadline = tick() + duration + (tween.__MHPortalRouted and 45 or 3)

    while myToken == RAID_FIXED.flightToken and tick() < deadline do
        if keepGoing and not keepGoing() then break end
        if not hrp.Parent then break end
        hrp.AssemblyLinearVelocity = Vector3.zero
        hrp.AssemblyAngularVelocity = Vector3.zero
        local st = tween.PlaybackState
        if st == Enum.PlaybackState.Completed or st == Enum.PlaybackState.Cancelled then break end
        RunService.Heartbeat:Wait()
    end

    local currentRoot = getPlayerRoot()
    local reached = currentRoot ~= nil
        and (tween.PlaybackState == Enum.PlaybackState.Completed
            or (currentRoot.Position - targetCFrame.Position).Magnitude <= 12)
    if tween.PlaybackState == Enum.PlaybackState.Playing then
        pcall(function() tween:Cancel() end)
    end

    if myToken ~= RAID_FIXED.flightToken then return false end
    if currentRoot and reached then
        currentRoot.CFrame = targetCFrame
        currentRoot.AssemblyLinearVelocity = Vector3.zero
        currentRoot.AssemblyAngularVelocity = Vector3.zero
    end
    RAID_FIXED.flightTween = nil
    RAID_FIXED.flying = false
    return reached == true
end

-- ---------- Nút RaidSummon2 + remote ----------
local function findRaidSummonDetector()
    local map = workspace:FindFirstChild("Map")
    if not map then return nil end
    local directSummon
    if World2 then
        local circle = map:FindFirstChild("CircleIsland")
        directSummon = circle and circle:FindFirstChild("RaidSummon2")
    elseif World3 then
        local boat = map:FindFirstChild("Boat Castle")
        directSummon = boat and boat:FindFirstChild("RaidSummon2")
    end
    if directSummon then
        local button = directSummon:FindFirstChild("Button")
        local mainPart = button and button:FindFirstChild("Main")
        local detector = mainPart and mainPart:FindFirstChildOfClass("ClickDetector")
        if detector then return detector end
        detector = directSummon:FindFirstChildWhichIsA("ClickDetector", true)
        if detector then return detector end
    end
    if RAID_FIXED._detCache and RAID_FIXED._detCache.Parent then return RAID_FIXED._detCache end
    if tick() - (RAID_FIXED._detScanAt or 0) < 3 then return nil end
    RAID_FIXED._detScanAt = tick()
    local scope = (World3 and map:FindFirstChild("Boat Castle")) or (World2 and map:FindFirstChild("CircleIsland")) or map
    for _, obj in ipairs(scope:GetDescendants()) do
        if obj:IsA("ClickDetector") then
            local parent = obj.Parent
            for _ = 1, 8 do
                if not parent then break end
                if parent.Name == "RaidSummon2" then
                    RAID_FIXED._detCache = obj
                    return obj
                end
                parent = parent.Parent
            end
        end
    end
    return nil
end

-- InvokeServer có timeout (tránh treo vĩnh viễn nếu server không trả lời).
local function invokeRemote(remote, timeout, ...)
    local args = table.pack(...)
    local done, ok, res = false, false, nil
    task.spawn(function()
        ok, res = pcall(function() return remote:InvokeServer(table.unpack(args, 1, args.n)) end)
        done = true
    end)
    local deadline = tick() + (timeout or 5)
    while not done and tick() < deadline do task.wait(0.05) end
    return done and ok, res
end

local function releaseRaidControl()
    if not raidFarmEnabled() then
        setRaidHold(nil)
        setRaidNoclip(false)
        restoreCharacterCollision()
    end
end

local function prepareRaidRoom()
    local commF = getCommF()
    local target = getRaidRoomTarget()
    if not commF or not target then return false, "Không xác định được phòng Raid" end
    local hrp = getPlayerRoot()
    if not hrp then return false, "Chưa có nhân vật" end

    unequipRaidTools()
    task.wait(0.1)
    task.spawn(function() pcall(function() LocalPlayer:RequestStreamAroundAsync(target.Position) end) end)

    setRaidNoclip(true)
    cancelFarmTween()
    if currentRaidTween then pcall(function() currentRaidTween:Cancel() end); currentRaidTween = nil end

    local detector = findRaidSummonDetector()
    if detector and detector.Parent and detector.Parent:IsA("BasePart") then
        target = CFrame.new(detector.Parent.Position + Vector3.new(0, 4, 0))
    elseif World3 and (hrp.Position - target.Position).Magnitude > 600 then
        setStatus("Sea 3: requestEntrance...")
        invokeRemote(commF, 5, "requestEntrance", Vector3.new(-5075.50927734375, 314.5155029296875, -3150.0224609375))
        task.wait(0.6)
        detector = findRaidSummonDetector()
        if detector and detector.Parent and detector.Parent:IsA("BasePart") then
            target = CFrame.new(detector.Parent.Position + Vector3.new(0, 4, 0))
        end
    end

    setStatus(World3 and "Sea 3: tới phòng Raid" or "Sea 2: tới phòng Raid")
    if not raidFlyTo(target, flySpeed, function() return raidStartEnabled() or raidBuyEnabled() end) then
        return false, "Bay tới phòng Raid bị gián đoạn"
    end
    setRaidHold(target)
    invokeRemote(commF, 5, "SetSpawnPoint")
    task.wait(0.35)
    return true, "Reached the Raid room"
end

-- ---------- MUA CHIP ----------
-- Trả về (ok, message). Chỉ mua khi: đang bật Auto Buy, chưa có chip, không ở trong Raid.
local function buySelectedRaidChip()
    if not (World2 or World3) then return false, "Raid chỉ hỗ trợ Sea 2/Sea 3" end
    if RAID_FIXED.running or RAID_FIXED.starting then return false, "Raid hiện tại chưa kết thúc - chưa mua chip mới" end
    if isInRaidMap() or isRaidActive() then return false, "Đang ở trong/đang có Raid - khóa mua chip" end
    if hasSpecialMicrochip() then
        RAID_FIXED.buyFailStreak = 0
        return true, "Đã có Special Microchip"
    end
    if RAID_FIXED.buying then return false, "Đang mua chip..." end
    if tick() < RAID_FIXED.nextBuyAt then return false, "Đang chờ cooldown mua chip" end

    local commF = getCommF()
    if not commF then return false, "Không tìm thấy Remotes.CommF_" end

    RAID_FIXED.buying = true
    RAID_FIXED.buyingAt = tick()
    -- Cooldown tăng dần khi thất bại liên tiếp (tránh spam server khi hết Beli/Fragments).
    local backoff = math.min(90, RAID_FIXED.buyCooldown * (2 ^ math.min(RAID_FIXED.buyFailStreak, 3)))
    RAID_FIXED.nextBuyAt = tick() + backoff

    local selected = selectedRaidChip or _G.SelectChip or "Flame"
    local serverNames = RAID_CHIP_SERVER_NAMES[selected] or {selected}
    local lastReply

    local function stillAllowed()
        return raidBuyEnabled() and not isInRaidMap() and not isRaidActive()
    end

    local function tryBuy()
        for _, serverName in ipairs(serverNames) do
            if not stillAllowed() then return false end
            if hasSpecialMicrochip() then return true end
            setStatus("Đang mua " .. tostring(selected) .. " Chip (" .. tostring(serverName) .. ")")
            local okSel, reply = invokeRemote(commF, 6, "RaidsNpc", "Select", serverName)
            raidLog("RaidsNpc Select", serverName, okSel, reply)
            if reply ~= nil then lastReply = reply end
            local deadline = tick() + 3
            repeat task.wait(0.1) until hasSpecialMicrochip() or tick() >= deadline
            if hasSpecialMicrochip() then return true end
        end
        return false
    end

    local okRun, gotChip = pcall(function()
        if tryBuy() then return true end
        -- Remote từ xa không được -> bay tới NPC rồi thử lại.
        local target = getRaidRoomTarget()
        local root = getPlayerRoot()
        if target and root and (root.Position - target.Position).Magnitude > 150 and stillAllowed() then
            setStatus("Bay tới NPC Raid để mua chip...")
            task.spawn(function() pcall(function() LocalPlayer:RequestStreamAroundAsync(target.Position) end) end)
            if raidFlyTo(target, flySpeed, stillAllowed) then
                setRaidHold(target)
                task.wait(0.5)
                local got = tryBuy()
                if not raidFarmEnabled() then
                    setRaidHold(nil)
                    setRaidNoclip(false)
                    restoreCharacterCollision()
                end
                return got
            end
        end
        return false
    end)

    RAID_FIXED.buying = false
    if okRun and gotChip then
        RAID_FIXED.buyFailStreak = 0
        RAID_FIXED.nextBuyAt = tick() + 1
        setStatus("Special Microchip received")
        return true, "Special Microchip received"
    end
    RAID_FIXED.buyFailStreak += 1
    local msg = "Chưa nhận được chip (kiểm tra Beli/Fragments)"
    if lastReply ~= nil then msg = msg .. " | Server: " .. tostring(lastReply) end
    return false, msg
end

-- ---------- START RAID ----------
local function clickRaidSummon()
    if not (World2 or World3) then return false, "Không ở Sea 2/Sea 3" end
    if isInRaidMap() then
        setStatus("Đang trong map Raid - phải farm xong và rời map mới Start tiếp")
        return false, RAID_FIXED.lastStatus
    end
    if RAID_FIXED.running then return false, "Raid hiện tại vẫn đang farm" end
    if isRaidActive() then return true, "Raid đang chạy" end
    if not hasSpecialMicrochip() then return false, "No Special Microchip" end
    if not raidStartEnabled() then return false, "Auto Start Raid đang tắt" end
    if RAID_FIXED.starting then return false, "Đang Start Raid..." end
    if tick() < RAID_FIXED.nextStartAt then return false, "Đang chờ cooldown Start Raid" end

    RAID_FIXED.starting = true
    RAID_FIXED.startingAt = tick()
    local backoff = math.min(60, RAID_FIXED.startCooldown * (2 ^ math.min(RAID_FIXED.startFailStreak, 3)))
    RAID_FIXED.nextStartAt = tick() + backoff
    local mySession = RAID_FIXED.session
    local function sessionOk() return mySession == RAID_FIXED.session end

    local function doStart()
        if isInRaidMap() then return false, "Đã ở trong map Raid - không Start lượt mới" end
        local roomOk, roomMsg = prepareRaidRoom()
        if not roomOk then return false, roomMsg end
        if isInRaidMap() then return false, "Nhân vật đã vào map Raid - hủy Start" end

        local detector
        local detectorDeadline = tick() + RAID_FIXED.detectorWaitTimeout
        repeat
            if not sessionOk() then return false, "Nhân vật đã hồi sinh/hủy phiên" end
            if isInRaidMap() then return false, "Đã vào map Raid" end
            detector = findRaidSummonDetector()
            if detector or isRaidActive() or not raidStartEnabled() then break end
            task.wait(0.5)
        until tick() >= detectorDeadline

        if isRaidActive() then return true, "Raid đang chạy" end
        if not raidStartEnabled() then return false, "Đã tắt Start Raid" end
        if not detector then return false, "Không tìm thấy RaidSummon2 (map chưa tải - đứng gần phòng Raid)" end
        if typeof(fireclickdetector) ~= "function" and not (okVIM and VirtualInputManager) then
            return false, "Executor không hỗ trợ fireclickdetector/VirtualInputManager"
        end

        local buttonPart = detector.Parent
        if buttonPart and buttonPart:IsA("BasePart") then
            local root = getPlayerRoot()
            if root and (root.Position - buttonPart.Position).Magnitude > 10 then
                local nearCF = CFrame.new(buttonPart.Position + Vector3.new(0, 4, 0))
                if raidFlyTo(nearCF, flySpeed, raidStartEnabled) then setRaidHold(nearCF) end
            end
        end

        unequipRaidTools()
        task.wait(0.15)
        RAID_FIXED.completed = false

        for attempt = 1, RAID_FIXED.clickRetries do
            if not sessionOk() or not raidStartEnabled() then return false, "Đã hủy Start" end
            if isInRaidMap() then return false, "Đã vào map Raid" end
            if isRaidActive() then return true, "Raid đang chạy" end
            detector = findRaidSummonDetector() or detector
            setStatus("Start Raid lần " .. tostring(attempt))

            local ok, err = pcall(function()
                unequipRaidTools()
                task.wait(0.08)
                -- Mỗi lần thử chỉ dùng MỘT phương thức click, tránh click kép.
                if typeof(fireclickdetector) == "function" then
                    fireclickdetector(detector)
                else
                    local cam = workspace.CurrentCamera
                    local part = detector.Parent
                    if not (cam and part and part:IsA("BasePart")) then error("Không có phương thức click RaidSummon2") end
                    cam.CFrame = CFrame.lookAt(cam.CFrame.Position, part.Position)
                    local v, onScreen = cam:WorldToViewportPoint(part.Position)
                    if onScreen then
                        VirtualInputManager:SendMouseButtonEvent(v.X, v.Y, 0, true, game, 0)
                        task.wait(0.05)
                        VirtualInputManager:SendMouseButtonEvent(v.X, v.Y, 0, false, game, 0)
                    end
                end
            end)

            if not ok then
                raidLog("click lỗi:", err)
            else
                -- Xác nhận: Raid xuất hiện, hoặc chip đã bị tiêu (server nhận) -> chờ lâu hơn.
                local verifyDeadline = tick() + 3
                local chipUsed = false
                while tick() < verifyDeadline do
                    if not sessionOk() then return false, "Phiên Raid đã bị hủy" end
                    if isRaidActive() then
                        setStatus("Raid started")
                        return true, "Raid started"
                    end
                    if not chipUsed and not hasSpecialMicrochip() then
                        chipUsed = true
                        verifyDeadline = tick() + 30
                        setStatus("Server đã nhận chip - chờ Raid xuất hiện...")
                    end
                    task.wait(0.2)
                end
                if chipUsed then break end -- không click lại khi chip đã tiêu
            end
            if attempt < RAID_FIXED.clickRetries then task.wait(0.35) end
        end

        setRaidHold(nil)
        setRaidNoclip(false)
        restoreCharacterCollision()
        return false, "Đã click nhưng server chưa tạo Raid"
    end

    local okCall, ok, msg = pcall(doStart)
    RAID_FIXED.starting = false
    if not okCall then
        msg = "Lỗi Start Raid: " .. tostring(ok)
        ok = false
        raidLog(msg)
    end
    if ok then
        RAID_FIXED.startFailStreak = 0
        setRaidHold(nil)
        cancelRaidFlight()
    else
        RAID_FIXED.startFailStreak += 1
    end
    releaseRaidControl()
    return ok, msg
end

-- ---------- Quái Raid ----------
local function enemyAlive(enemy)
    if not enemy or not enemy.Parent then return false end
    local hum = enemy:FindFirstChildOfClass("Humanoid")
    return hum ~= nil and hum.Health > 0
end

local function getHighestRaidIsland()
    local best
    for _, it in ipairs(getRealIslands()) do
        if not best or it.index > best.index then best = it end
    end
    if best then return best.index, CFrame.new(best.pos) end
    return nil, nil
end

-- Chọn quái gần nhất thuộc đảo `islandIdx` (nil = mọi đảo Raid). Có fallback khi chưa neo được đảo.
local function getRaidEnemy(islandIdx)
    local enemiesFolder = workspace:FindFirstChild("Enemies")
    local hrp = getPlayerRoot()
    if not enemiesFolder or not hrp then return nil end

    local anchors, radius = {}, 900
    if islandIdx then
        local p = getIslandPos(islandIdx)
        if p then anchors[1] = p end
    else
        for _, it in ipairs(getRealIslands()) do anchors[#anchors + 1] = it.pos end
    end

    local lobbyCF = getRaidRoomTarget()
    local nearLobby = lobbyCF ~= nil and (lobbyCF.Position - hrp.Position).Magnitude < 900
    local timer = getRaidTimer()
    local timerOn = timer ~= nil and timer.Visible == true
    local best, bestDist = nil, math.huge
    local bestAny, bestAnyDist = nil, math.huge

    for _, enemy in ipairs(enemiesFolder:GetChildren()) do
        local eh = enemy:FindFirstChild("HumanoidRootPart")
        local hum = enemy:FindFirstChildOfClass("Humanoid")
        if eh and hum and hum.Health > 0 then
            local d = (eh.Position - hrp.Position).Magnitude
            if d < bestAnyDist then bestAnyDist, bestAny = d, enemy end
            local inArea = false
            if #anchors == 0 then
                inArea = (timerOn or not nearLobby) and d <= 1200
            else
                for _, pos in ipairs(anchors) do
                    if (eh.Position - pos).Magnitude <= radius then inArea = true break end
                end
                if not inArea and d <= 250 then inArea = true end
            end
            if inArea and d < bestDist then bestDist, best = d, enemy end
        end
    end

    if best then return best end
    if (timerOn or RAID_FIXED.running or RAID_FIXED.entered) and bestAny and bestAnyDist <= 2000 then
        if nearLobby and bestAnyDist > 80 then return nil end
        return bestAny
    end
    return nil
end

-- ---------- Khóa vị trí trên đầu quái ----------
function stopRaidPositionLock()
    if RAID_FIXED.lockConnection then
        pcall(function() RAID_FIXED.lockConnection:Disconnect() end)
        RAID_FIXED.lockConnection = nil
    end
    RAID_FIXED.lockEnemy = nil
    local hrp = getPlayerRoot()
    if hrp then
        hrp.AssemblyLinearVelocity = Vector3.zero
        hrp.AssemblyAngularVelocity = Vector3.zero
    end
end

local function startRaidPositionLock(enemy)
    RAID_FIXED.lockEnemy = enemy
    setRaidHold(nil)
    if RAID_FIXED.lockConnection then return end
    RAID_FIXED.lockConnection = RunService.Heartbeat:Connect(function()
        local locked = RAID_FIXED.lockEnemy
        if not raidFarmEnabled() or not locked or not locked.Parent then return end
        local eh = locked:FindFirstChild("HumanoidRootPart")
        local ehum = locked:FindFirstChildOfClass("Humanoid")
        if not eh or not ehum or ehum.Health <= 0 then return end
        local hrp = getPlayerRoot()
        if not hrp then return end
        local hum = LocalPlayer.Character and LocalPlayer.Character:FindFirstChildOfClass("Humanoid")
        if hum then hum.AutoRotate = false end
        local head = locked:FindFirstChild("Head")
        local pos = (head and head.Position or eh.Position) + Vector3.new(0, math.clamp(RAID_FIXED.height(), 4, 40), 0)
        local _, yaw = eh.CFrame:ToOrientation()
        local newCF = CFrame.new(pos) * CFrame.fromOrientation(0, yaw, 0)
        if newCF.Position ~= newCF.Position then return end -- NaN guard
        hrp.CFrame = newCF
        hrp.AssemblyLinearVelocity = Vector3.zero
        hrp.AssemblyAngularVelocity = Vector3.zero
    end)
end

-- ---------- KILL AURA ----------
-- Gom quái theo nhịp về một điểm dưới chân; Fast Attack lo sát thương
-- (getAliveAttackTargets dùng killAuraRadius/killAuraMaxTargets khi killAuraActive = true).
function RAID_FIXED.stopAura()
    RAID_FIXED.killAuraActive = false
    RAID_FIXED.auraHoldCF = nil
    if RAID_FIXED.auraConnection then
        pcall(function() RAID_FIXED.auraConnection:Disconnect() end)
        RAID_FIXED.auraConnection = nil
    end
end

function RAID_FIXED.startAura()
    RAID_FIXED.killAuraActive = true
    if RAID_FIXED.auraConnection then return end
    local nextPulse = 0
    RAID_FIXED.auraConnection = RunService.Heartbeat:Connect(function()
        if not RAID_FIXED.killAuraActive then return end
        local now = tick()
        if now < nextPulse then return end
        nextPulse = now + BRING_SCAN_INTERVAL

        local hold = RAID_FIXED.auraHoldCF
        local islPos = getIslandPos(RAID_FIXED.auraIsland)
        if not hold or not islPos then return end

        local gather = Vector3.new(hold.Position.X, RAID_FIXED.auraGroundY, hold.Position.Z)
        bringMobsStable(gather, 650, BRING_MAX_TARGETS, function(mob, mobRoot)
            return mob ~= targetEnemy and (mobRoot.Position - islPos).Magnitude <= 650
        end)
    end)
end

function RAID_FIXED.scan()
    local hrp = getPlayerRoot()
    if not hrp then return false, "chưa có nhân vật" end
    if not isRaidActive() then return false, "Raid chưa chạy" end
    local inMap, dist = isInRaidMap()
    if inMap then return true, string.format("đứng cách đảo Raid %d studs", math.floor(dist)) end
    return false, "chưa thấy đảo / quái Raid"
end

-- ---------- FARM RAID ----------
local function farmRaidIslands()
    if not (World2 or World3) or not raidFarmEnabled() then return false end
    if not playerInsideRaid() then return false end -- chưa bị đưa vào map thì không bay
    if not detectRaidEntry() and getRaidEnemy(nil) == nil then return false end
    unequipRaidTools()

    local mySession = RAID_FIXED.session
    local inactiveSince
    local function alive()
        if mySession ~= RAID_FIXED.session or not raidFarmEnabled() then return false end
        if detectRaidEntry() then inactiveSince = nil return true end
        inactiveSince = inactiveSince or tick()
        return (tick() - inactiveSince) < 6 -- chịu được nhấp nháy Timer/streaming ngắn
    end

    RAID_FIXED.running = true
    RAID_FIXED.entered = true
    RAID_FIXED.activeSince = RAID_FIXED.activeSince or tick()
    setRaidNoclip(true)
    stopRaidPositionLock()
    setRaidHold(nil)
    pcall(function()
        if sethiddenproperty then sethiddenproperty(LocalPlayer, "SimulationRadius", math.huge) end
    end)

    local raidHumanoid = LocalPlayer.Character and LocalPlayer.Character:FindFirstChildOfClass("Humanoid")
    local oldAutoRotate = raidHumanoid and raidHumanoid.AutoRotate
    if raidHumanoid then raidHumanoid.AutoRotate = false end

    local lastEquip, heldIsland, curIsland = 0, 0, 0
    local clearedSince
    local lastProgressAt = tick()
    local lastGlobalScan, cachedGlobal = 0, nil

    local function globalEnemy()
        local now = tick()
        if now - lastGlobalScan >= 0.8 then
            lastGlobalScan = now
            cachedGlobal = getRaidEnemy(nil)
        end
        if not enemyAlive(cachedGlobal) then cachedGlobal = nil end
        return cachedGlobal
    end
    local function lowestIsland()
        local best
        for _, it in ipairs(getRealIslands()) do if not best or it.index < best then best = it.index end end
        return best
    end
    local function nextIsland(from)
        local best
        for _, it in ipairs(getRealIslands()) do
            if it.index > from and (not best or it.index < best) then best = it.index end
        end
        return best
    end
    local function nearestIslandToPlayer()
        local root = getPlayerRoot()
        if not root then return nil, math.huge end
        local bi, bd = nil, math.huge
        for _, it in ipairs(getRealIslands()) do
            local d = (it.pos - root.Position).Magnitude
            if d < bd then bi, bd = it.index, d end
        end
        return bi, bd
    end

    while alive() do
        if tick() - lastEquip >= 0.6 then
            lastEquip = tick()
            pcall(equipSelectedWeapon)
        end

        -- Xác định đảo hiện tại: ưu tiên đảo gần người chơi, nếu không thì đảo thấp nhất còn tồn tại.
        if curIsland == 0 or not getIslandPos(curIsland) then
            curIsland = nextIsland(curIsland) or lowestIsland() or 0
            clearedSince, heldIsland = nil, 0
        end
        do
            local pi, pd = nearestIslandToPlayer()
            if pi and pd <= 1100 and pi ~= curIsland then
                curIsland = pi
                clearedSince, heldIsland = nil, 0
                lastProgressAt = tick()
                RAID_FIXED.currentIsland = curIsland
                setStatus("Định vị nhân vật tại đảo Raid " .. tostring(curIsland))
            end
        end
        RAID_FIXED.currentIsland = curIsland

        local enemy = curIsland > 0 and getRaidEnemy(curIsland) or nil
        if enemy and not enemyAlive(enemy) then enemy = nil end
        enemy = enemy or globalEnemy()

        if enemy and enemy:FindFirstChild("HumanoidRootPart") and enemyAlive(enemy) then
            lastProgressAt = tick()
            clearedSince = nil
            targetEnemy = enemy
            local eh = enemy.HumanoidRootPart
            local hrp = getPlayerRoot()
            local auraOn = (_G.RaidKillAura ~= false) and curIsland >= (tonumber(_G.RaidKillAuraIsland) or 4)
            if not auraOn and RAID_FIXED.killAuraActive then RAID_FIXED.stopAura() end

            -- Đảo thường: gom quái về chỗ quái mục tiêu.
            if hrp and not auraOn then
                local islPos = getIslandPos(curIsland)
                bringMobsStable(eh.Position, 650, BRING_MAX_TARGETS, function(other, mobRoot)
                    return other ~= enemy and (not islPos or (mobRoot.Position - islPos).Magnitude <= 650)
                end)
            end

            if auraOn and hrp then
                stopRaidPositionLock()
                local desired = CFrame.new(eh.Position + Vector3.new(0, RAID_FIXED.height(), 0))
                local moved = RAID_FIXED.auraHoldCF
                    and (RAID_FIXED.auraHoldCF.Position - desired.Position).Magnitude > 80
                -- Neo lại khi đổi đảo, chưa có neo, hoặc cụm quái đã dời quá xa neo cũ.
                if RAID_FIXED.auraIsland ~= curIsland or not RAID_FIXED.auraHoldCF or moved then
                    RAID_FIXED.stopAura()
                    RAID_FIXED.auraIsland = curIsland
                    RAID_FIXED.auraGroundY = eh.Position.Y
                    RAID_FIXED.auraHoldCF = desired
                end
                local hold = RAID_FIXED.auraHoldCF
                if (hrp.Position - hold.Position).Magnitude > 12 then
                    setStatus("Kill Aura: bay tới cụm quái đảo " .. tostring(curIsland))
                    if raidFlyTo(hold, flySpeed, alive) then setRaidHold(hold) end
                else
                    if RAID_FIXED.holdCF ~= hold then setRaidHold(hold) end
                    RAID_FIXED.startAura()
                    setStatus("Kill Aura đảo " .. tostring(curIsland) .. " - đang gom & diệt quái")
                end
            elseif hrp then
                RAID_FIXED.stopAura()
                local head = enemy:FindFirstChild("Head")
                local targetPos = (head and head.Position or eh.Position) + Vector3.new(0, RAID_FIXED.height(), 0)
                if (hrp.Position - targetPos).Magnitude > 55 then
                    stopRaidPositionLock()
                    setStatus("Bay tới quái Raid (đảo " .. tostring(curIsland) .. ")")
                    pcall(function() LocalPlayer:RequestStreamAroundAsync(eh.Position) end)
                    raidFlyTo(CFrame.new(targetPos), flySpeed, function() return alive() and enemyAlive(enemy) end)
                else
                    setStatus("Đang diệt quái Raid (đảo " .. tostring(curIsland) .. ")")
                    startRaidPositionLock(enemy)
                end
            end
        else
            -- Hết quái ở đảo hiện tại.
            targetEnemy = nil
            RAID_FIXED.stopAura()
            stopRaidPositionLock()
            clearedSince = clearedSince or tick()

            local nxt = (tick() - clearedSince >= 1.5) and nextIsland(curIsland) or nil

            -- Đảo cuối đã sạch đủ lâu -> Raid hoàn thành. Raid tự đưa ra ngoài; không tự reset ở đây.
            if not nxt and tick() - clearedSince > 20 and curIsland >= (tonumber(RAID_FIXED.finalIsland) or 5) then
                RAID_FIXED.completed = true
                RAID_FIXED.awaitingExit = true
                RAID_FIXED.exitDeadline = tick() + 40
                setStatus("🏁 Raid hoàn thành -> chờ rời map trước lượt mới")
                raidLog("Raid completed")
                break
            end

            if nxt then
                curIsland = nxt
                lastProgressAt = tick()
                heldIsland, clearedSince = 0, nil
                setStatus("Chuyển sang đảo Raid " .. tostring(curIsland))
            elseif tick() - lastProgressAt > 18 then
                lastProgressAt = tick()
                local highest = getHighestRaidIsland()
                if highest and highest > curIsland then
                    curIsland = highest
                    heldIsland, clearedSince = 0, nil
                    setStatus("Tự đồng bộ lại Raid -> đảo " .. tostring(curIsland))
                else
                    local any = globalEnemy()
                    if any then
                        targetEnemy = any
                        setStatus("Tìm thấy quái ngoài đảo hiện tại -> farm")
                    else
                        local p = getIslandPos(curIsland)
                        if p then pcall(function() LocalPlayer:RequestStreamAroundAsync(p) end) end
                        setStatus("Đang quét lại quái Raid (đảo #" .. tostring(curIsland) .. ")")
                    end
                end
            end

            local p = curIsland > 0 and getIslandPos(curIsland) or nil
            if p then
                local dest = CFrame.new(p + Vector3.new(0, RAID_FIXED.height(), 0))
                if heldIsland ~= curIsland then
                    pcall(function() LocalPlayer:RequestStreamAroundAsync(p) end)
                    if raidFlyTo(dest, flySpeed, alive) then
                        heldIsland = curIsland
                        setRaidHold(dest)
                    end
                else
                    setStatus("Chờ quái đảo Raid " .. tostring(curIsland))
                end
            else
                setStatus("Đang chờ đảo Raid xuất hiện")
            end
            task.wait(0.22)
        end
        task.wait(0.08)
    end

    RAID_FIXED.stopAura()
    stopRaidPositionLock()
    setRaidHold(nil)
    targetEnemy = nil

    raidHumanoid = LocalPlayer.Character and LocalPlayer.Character:FindFirstChildOfClass("Humanoid")
    if raidHumanoid and oldAutoRotate ~= nil then raidHumanoid.AutoRotate = oldAutoRotate end

    if mySession == RAID_FIXED.session then
        setRaidNoclip(false)
        restoreCharacterCollision()
        RAID_FIXED.currentIsland = 0
        RAID_FIXED.running = false
        setStatus(isRaidActive() and "Đang chờ Raid kết thúc" or "Raid kết thúc")
    end
    return true
end

-- =========================================================
-- ĐIỀU PHỐI RAID (một vòng duy nhất)
-- IDLE -> BUY -> CHIP_READY -> START -> WAIT_RAID -> FARMING -> WAIT_EXIT -> COOLDOWN -> ...
-- =========================================================
local function setRaidCoordinatorState(state, message)
    RAID_FIXED.coordinatorState = state
    setStatus(message)
end

local function launchRaidAction(kind, actionFn)
    if RAID_FIXED.actionBusy then return false end
    RAID_FIXED.actionBusy = true
    RAID_FIXED.actionKind = kind
    local launchSession = RAID_FIXED.session
    setRaidCoordinatorState(string.upper(kind), kind == "buy" and "Đang xử lý mua chip..." or "Đang chuẩn bị Start Raid...")

    _G.MHSpawn(function()
        local okCall, result, message = pcall(actionFn)
        RAID_FIXED.actionBusy = false
        RAID_FIXED.actionKind = nil
        if launchSession ~= RAID_FIXED.session then return end -- phiên đã bị hủy, bỏ kết quả cũ

        if not okCall then
            setRaidCoordinatorState("RECOVER", "Lỗi " .. tostring(kind) .. ": " .. tostring(result))
            RAID_FIXED._nextActionAt = tick() + 4
        elseif result then
            if kind == "buy" then
                setRaidCoordinatorState("CHIP_READY", message or "Đã xác nhận có Special Microchip")
            else
                setRaidCoordinatorState("WAIT_RAID", message or "Đã gửi Start Raid, đang chờ server xác nhận")
                RAID_FIXED._startVerifyUntil = tick() + 35
            end
        else
            setRaidCoordinatorState("RECOVER", message or (kind .. " chưa thành công"))
            RAID_FIXED._nextActionAt = tick() + 5
        end
    end)
    return true
end

local function startRaidFarmWorker()
    if RAID_FIXED.farmWorkerActive or RAID_FIXED.running then return false end
    if tick() < (RAID_FIXED.nextFarmAt or 0) then return false end
    RAID_FIXED.farmWorkerActive = true -- khóa trước khi spawn để không tạo worker trùng
    RAID_FIXED.nextFarmAt = tick() + 1
    _G.MHSpawn(function()
        local okCall, result = pcall(farmRaidIslands)
        RAID_FIXED.farmWorkerActive = false
        if not okCall then
            RAID_FIXED.running = false
            RAID_FIXED.nextFarmAt = tick() + 3
            setRaidCoordinatorState("RECOVER", "Raid farm gặp lỗi: " .. tostring(result))
            return
        end
        if result and RAID_FIXED.completed then
            RAID_FIXED.awaitingExit = true
            setRaidCoordinatorState("WAIT_EXIT", "Raid hoàn thành; đang chờ rời khỏi map Raid")
        elseif raidFarmEnabled() and (isRaidActive() or isInRaidMap()) then
            RAID_FIXED.nextFarmAt = tick() + 2
            setRaidCoordinatorState("RECOVER", "Farm worker kết thúc sớm; đồng bộ lại trạng thái Raid")
        end
    end)
    return true
end

_G.MHSpawn(function()
    while task.wait(0.4) do
        pcall(function()
            local buyOn, startOn, farmOn = raidBuyEnabled(), raidStartEnabled(), raidFarmEnabled()
            local enabled = buyOn or startOn or farmOn

            -- Giải phóng tác vụ bị kẹt.
            if RAID_FIXED.starting and tick() - (RAID_FIXED.startingAt or tick()) > 75 then
                RAID_FIXED.session += 1
                RAID_FIXED.starting = false
                RAID_FIXED.actionBusy = false
                RAID_FIXED.actionKind = nil
                setRaidHold(nil)
                cancelRaidFlight()
                RAID_FIXED._nextActionAt = tick() + 5
                setRaidCoordinatorState("RECOVER", "Start Raid quá thời hạn; đã hủy và chờ thử lại")
            end
            if RAID_FIXED.buying and tick() - (RAID_FIXED.buyingAt or tick()) > 75 then
                RAID_FIXED.session += 1
                RAID_FIXED.buying = false
                RAID_FIXED.actionBusy = false
                RAID_FIXED.actionKind = nil
                cancelRaidFlight()
                RAID_FIXED._nextActionAt = tick() + 5
                setRaidCoordinatorState("RECOVER", "Mua chip quá thời hạn; đang khôi phục trạng thái")
            end

            -- Tắt hết tính năng: dọn sạch.
            if not enabled then
                if RAID_FIXED.running or RAID_FIXED.farmWorkerActive or RAID_FIXED.starting or RAID_FIXED.buying
                    or RAID_FIXED.holdCF or RAID_FIXED.noclipEnabled or RAID_FIXED.flying then
                    RAID_FIXED.session += 1
                    RAID_FIXED.stopAura()
                    stopRaidPositionLock()
                    setRaidHold(nil)
                    cancelRaidFlight()
                    setRaidNoclip(false)
                    restoreCharacterCollision()
                    RAID_FIXED.running = false
                    RAID_FIXED.entered = false
                    RAID_FIXED.actionBusy = false
                    RAID_FIXED.awaitingExit = RAID_FIXED.awaitingExit or RAID_FIXED.completed
                end
                setRaidCoordinatorState("IDLE", "Raid automation đang tắt")
                return
            end

            if not (World2 or World3) then
                setRaidCoordinatorState("UNAVAILABLE", "Raid chỉ hỗ trợ Sea 2 / Sea 3")
                return
            end

            local raidDetected, reason = detectRaidEntry()
            local inRaidMap = isInRaidMap()
            local raidActive = isRaidActive()

            -- Raid vừa xong: tuyệt đối không mua/start lại khi còn trong map.
            if RAID_FIXED.awaitingExit or (RAID_FIXED.completed and inRaidMap) then
                if inRaidMap or raidActive then
                    RAID_FIXED.awaitingExit = true
                    setRaidCoordinatorState("WAIT_EXIT", "Raid đã xong; chờ rời map Raid mới mở lượt tiếp theo")
                    -- Nếu game không tự đưa ra ngoài sau 40s thì mới reset nhân vật (tắt bằng _G.RaidResetAfter=false).
                    if RAID_FIXED.exitDeadline and tick() > RAID_FIXED.exitDeadline then
                        RAID_FIXED.exitDeadline = nil
                        if _G.RaidResetAfter ~= false then
                            pcall(function()
                                local hm = LocalPlayer.Character and LocalPlayer.Character:FindFirstChildOfClass("Humanoid")
                                if hm then hm.Health = 0 end
                            end)
                        end
                    end
                    return
                end
                RAID_FIXED.awaitingExit = false
                RAID_FIXED.exitDeadline = nil
                RAID_FIXED.completed = false
                RAID_FIXED.wasActive = false
                RAID_FIXED.entered = false
                RAID_FIXED.activeSince = nil
                RAID_FIXED.currentIsland = 0
                RAID_FIXED.buyFailStreak, RAID_FIXED.startFailStreak = 0, 0
                RAID_FIXED._nextActionAt = tick() + 2
                setRaidCoordinatorState("COOLDOWN", "Đã rời map Raid; chuẩn bị chu kỳ mới")
                return
            end

            -- Đang ở trong Raid: chỉ farm, không mua chip, không click Start.
            if raidDetected or raidActive or inRaidMap then
                RAID_FIXED.wasActive = true
                RAID_FIXED._startVerifyUntil = nil
                RAID_FIXED.activeSince = RAID_FIXED.activeSince or tick()

                if farmOn and not RAID_FIXED.running and not RAID_FIXED.farmWorkerActive and not playerInsideRaid() then
                    setRaidCoordinatorState("WAIT_RAID", "Raid đã bắt đầu; đứng chờ được chuyển vào map Raid")
                elseif farmOn then
                    RAID_FIXED.entered = true
                    if not RAID_FIXED.farmWorkerActive and not RAID_FIXED.running then
                        setRaidCoordinatorState("FARMING", "Đã vào khu Raid (" .. tostring(reason or RAID_FIXED.activeReason or "đã xác nhận") .. "); khởi chạy farm")
                        startRaidFarmWorker()
                    elseif RAID_FIXED.running then
                        setRaidCoordinatorState("FARMING", RAID_FIXED.lastStatus or "Đang farm các đảo Raid")
                    end
                else
                    setRaidCoordinatorState("ACTIVE", "Raid đang chạy; bật Auto Raid để tự farm")
                end
                return
            end

            -- Vừa rời Raid mà không qua worker: mở lại chu kỳ.
            if RAID_FIXED.wasActive then
                RAID_FIXED.wasActive = false
                RAID_FIXED.entered = false
                RAID_FIXED.activeSince = nil
                RAID_FIXED.currentIsland = 0
                RAID_FIXED._nextActionAt = tick() + 2
            end

            if RAID_FIXED.actionBusy then
                setRaidCoordinatorState(string.upper(RAID_FIXED.actionKind or "BUSY"), RAID_FIXED.lastStatus)
                return
            end

            -- Sau khi Start: chờ server phản hồi, không click/mua lại trong lúc đó.
            if RAID_FIXED._startVerifyUntil then
                if raidActive or inRaidMap then
                    RAID_FIXED._startVerifyUntil = nil
                elseif tick() <= RAID_FIXED._startVerifyUntil then
                    setRaidCoordinatorState("WAIT_RAID", "Đã gửi yêu cầu Start; đang chờ server mở Raid")
                    return
                else
                    RAID_FIXED._startVerifyUntil = nil
                    RAID_FIXED._nextActionAt = tick() + 5
                    setRaidCoordinatorState("RECOVER", "Server chưa xác nhận Raid; kiểm tra chip và RaidSummon2")
                    return
                end
            end

            if tick() < (RAID_FIXED._nextActionAt or 0) then
                setRaidCoordinatorState("COOLDOWN", RAID_FIXED.lastStatus or "Đang chờ cooldown")
                return
            end

            -- Quyết định hành động: có chip -> Start (nếu bật); chưa có chip -> Buy (nếu bật).
            if hasSpecialMicrochip() then
                if startOn then
                    launchRaidAction("start", clickRaidSummon)
                elseif buyOn then
                    setRaidCoordinatorState("CHIP_READY", "Đã có chip; chờ bật Auto Start Raid")
                else
                    setRaidCoordinatorState("CHIP_READY", "Đã có Special Microchip")
                end
            elseif buyOn then
                launchRaidAction("buy", buySelectedRaidChip)
            elseif startOn then
                setRaidCoordinatorState("WAIT_CHIP", "Chưa có Special Microchip; hãy bật Auto Buy Chip")
            elseif farmOn then
                setRaidCoordinatorState("ARMED", "Auto Raid đã bật; đang chờ bạn vào khu Raid để tự farm")
            else
                setRaidCoordinatorState("IDLE", "Đang chờ bật Auto Buy Chip hoặc Auto Start Raid")
            end
        end)
    end
end)

end

-- AUTO LAW RAID (Sea 2)
;(function()
    local LAW = {status = "Disabled", lastBuy = 0, lastClick = 0, hover = nil, goal = nil}
    _G.MHLaw = LAW

    local function findOrder()
        local ef = workspace:FindFirstChild("Enemies")
        if not ef then return nil end
        for _, m in ipairs(ef:GetChildren()) do
            if string.lower(m.Name) == "order" then
                local hum = m:FindFirstChildOfClass("Humanoid")
                local hrp = m:FindFirstChild("HumanoidRootPart")
                if hum and hrp and hum.Health > 0 then return m end
            end
        end
        return nil
    end

    local function hasChip()
        for _, c in ipairs({LocalPlayer.Backpack, LocalPlayer.Character}) do
            if c and (c:FindFirstChild("Microchip") or c:FindFirstChild("Special Microchip")) then return true end
        end
        return false
    end

    local function findLawButton()
        local map = workspace:FindFirstChild("Map")
        local circle = map and map:FindFirstChild("CircleIsland")
        local summon = circle and circle:FindFirstChild("RaidSummon")
        return summon and summon:FindFirstChildWhichIsA("ClickDetector", true)
    end

    RunService.Heartbeat:Connect(function(dt)
        if not _G.AutoLawRaid then return end
        local hrp = getPlayerRoot()
        if not hrp then return end
        local goal
        local m = LAW.hover
        if m and m.Parent then
            local mh = m:FindFirstChild("HumanoidRootPart")
            if mh then goal = mh.Position + Vector3.new(0, RAID_FIXED.height(), 0) end
        end
        goal = goal or LAW.goal
        if not goal then return end
        local cur = hrp.Position
        local delta = goal - cur
        local dist = delta.Magnitude
        local newPos = dist <= 1.5 and goal or (cur + delta.Unit * math.min(dist, flySpeed * math.min(dt, 0.05)))
        hrp.CFrame = (hrp.CFrame - hrp.CFrame.Position) + newPos
        hrp.AssemblyLinearVelocity = Vector3.zero
        hrp.AssemblyAngularVelocity = Vector3.zero
    end)

    _G.MHSpawn(function()
        while task.wait(0.25) do
            if _G.AutoLawRaid and World2 then
                pcall(function()
                    local hrp = getPlayerRoot()
                    local hum = LocalPlayer.Character and LocalPlayer.Character:FindFirstChildOfClass("Humanoid")
                    if not hrp or not hum or hum.Health <= 0 then LAW.hover = nil; LAW.goal = nil return end
                    cancelFarmTween()
                    pcall(equipSelectedWeapon)

                    local boss = findOrder()
                    if boss then
                        LAW.hover = boss; LAW.goal = nil
                        targetEnemy = boss
                        LAW.status = "Fighting Order (Law)"
                        return
                    end
                    LAW.hover = nil
                    targetEnemy = nil

                    local det = findLawButton()
                    if not det then
                        local pos = Vector3.new(-5400, 315, -2700)
                        _G.MHSpawn(function() pcall(function() LocalPlayer:RequestStreamAroundAsync(pos) end) end)
                        LAW.goal = pos
                        LAW.status = "Flying to Circle Island..."
                        return
                    end
                    local btn = det.Parent
                    local bpos = btn:IsA("BasePart") and btn.Position or (btn:FindFirstChildWhichIsA("BasePart", true) or hrp).Position
                    LAW.goal = bpos + Vector3.new(0, 4, 0)

                    if not hasChip() and tick() - LAW.lastBuy > 12 then
                        LAW.lastBuy = tick()
                        local commF = getCommF()
                        if commF then
                            LAW.status = "Buying Microchip..."
                            pcall(function() commF:InvokeServer("BlackbeardReward", "Microchip", "2") end)
                        end
                    end

                    if (hrp.Position - bpos).Magnitude <= 20 then
                        if tick() - LAW.lastClick > 3 then
                            LAW.lastClick = tick()
                            LAW.status = "Summoning Order..."
                            if fireclickdetector then pcall(function() fireclickdetector(det) end) end
                        end
                    else
                        LAW.status = "Flying to Law summon button..."
                    end
                end)
            else
                LAW.hover = nil; LAW.goal = nil
                LAW.status = "Disabled"
            end
        end
    end)
end)()

-- =========================================================
-- FAST ATTACK
-- =========================================================
local RegisterAttack, RegisterHit, THit
FA.crra = 0

local function resolveCombatRemotes(force)
    if not force and tick() - FA.crra < 2 then return end
    FA.crra = tick()
    RegisterAttack, RegisterHit, THit = nil, nil, nil
    pcall(function()
        local modules = ReplicatedStorage:FindFirstChild("Modules")
        local net = modules and modules:FindFirstChild("Net")
        if not net then return end
        local function find(name)
            return net:FindFirstChild(name) or net:FindFirstChild(name, true)
        end
        RegisterAttack = find("RE/RegisterAttack")
        RegisterHit    = find("RE/RegisterHit")
        THit           = find("RE/THit")
    end)
end
resolveCombatRemotes(true)

FA.cap, FA.capA = nil, nil
FA._sending = false
pcall(function()
    if type(hookmetamethod) ~= "function" or type(getnamecallmethod) ~= "function" then return end
    local old
    old = hookmetamethod(game, "__namecall", (newcclosure or function(f) return f end)(function(self, ...)
        if not FA._sending and getnamecallmethod() == "FireServer" and typeof(self) == "Instance" then
            local nm = self.Name
            if nm == "RE/RegisterHit" then
                local a = table.pack(...)
                if typeof(a[1]) == "Instance" and type(a[2]) == "table" then FA.cap = a end
            elseif nm == "RE/RegisterAttack" then
                FA.capA = table.pack(...)
            end
        end
        return old(self, ...)
    end))
end)

local function mhSend(remote, packed)
    FA._sending = true
    local ok = pcall(function() remote:FireServer(table.unpack(packed, 1, packed.n)) end)
    FA._sending = false
    return ok
end

local function mhId()
    return tostring(LocalPlayer.UserId):sub(2, 4) .. tostring(coroutine.running()):sub(11, 15)
end

function FA.sendHit(validTargets, pairList)
    if not RegisterHit then return false end
    local first = validTargets[1].hrp
    if RegisterAttack then mhSend(RegisterAttack, FA.capA or table.pack(0)) end
    local out
    if FA.cap then
        out = table.pack(table.unpack(FA.cap, 1, FA.cap.n))
        out[1] = first
        out[2] = pairList
    else
        out = table.pack(first, pairList, {}, mhId())
        if not FA._warnedCap then
            FA._warnedCap = true
            warn("[Minh Hub] Fast Attack: chưa học được định dạng đánh. Hãy đánh thường (M1) 1 lần, script sẽ tự học.")
        end
    end
    return mhSend(RegisterHit, out)
end

local attackRadius = 90

local function getAttackLimit()
    if RAID_FIXED.killAuraActive then return RAID_FIXED.killAuraMaxTargets end
    return math.clamp(math.floor(tonumber(maxAttackTargets) or 2), 1, 6)
end

FA._snap, FA._snapAt = {}, 0
function FA.snapshot()
    local now = os.clock()
    if now - FA._snapAt < 0.05 then return FA._snap end
    FA._snapAt = now
    local out = {}
    local ef = workspace:FindFirstChild("Enemies")
    if ef then
        for _, m in ipairs(ef:GetChildren()) do
            if m:IsA("Model") then
                local hum = m:FindFirstChildOfClass("Humanoid")
                local h = m:FindFirstChild("HumanoidRootPart")
                if hum and h and hum.Health > 0 then out[#out + 1] = {model = m, hrp = h, hum = hum} end
            end
        end
    end
    FA._snap = out
    return out
end

function FA.getPlayerTargets(playerPos, limit)
    local list = {}
    if not FA.playerEnabled then return list end
    for _, plr in ipairs(Players:GetPlayers()) do
        if plr ~= LocalPlayer then
            local c = plr.Character
            local h = c and c:FindFirstChildOfClass("Humanoid")
            local r = c and c:FindFirstChild("HumanoidRootPart")
            if h and r and h.Health > 0 and not c:FindFirstChildOfClass("ForceField") then
                local d = (r.Position - playerPos).Magnitude
                if d <= attackRadius then list[#list + 1] = {model = c, hrp = r, dist = d, isPlayer = true} end
            end
        end
    end
    table.sort(list, function(a, b) return a.dist < b.dist end)
    local out = {}
    for i = 1, math.min(#list, limit) do out[i] = list[i] end
    return out
end

local function getAliveAttackTargets(maxTargets)
    local char = LocalPlayer.Character
    local playerHrp = char and char:FindFirstChild("HumanoidRootPart")
    if not playerHrp then return {} end
    local playerPos = playerHrp.Position
    local anchorPos = playerPos
    if typeof(targetEnemy) == "Instance" and targetEnemy.Parent then
        local tHrp = targetEnemy:FindFirstChild("HumanoidRootPart")
        if tHrp then anchorPos = tHrp.Position end
    end

    local maxAttackDistance = RAID_FIXED.killAuraActive and RAID_FIXED.killAuraRadius or attackRadius
    local candidates, seen = {}, {}
    local function add(mob)
        if typeof(mob) ~= "Instance" or not mob:IsA("Model") or seen[mob] then return end
        seen[mob] = true
        local hum = mob:FindFirstChildOfClass("Humanoid")
        local mobHrp = mob:FindFirstChild("HumanoidRootPart")
        if not hum or not mobHrp or hum.Health <= 0 then return end
        if (mobHrp.Position - playerPos).Magnitude <= maxAttackDistance then
            candidates[#candidates + 1] = {
                model = mob, hrp = mobHrp,
                dist = (mobHrp.Position - anchorPos).Magnitude,
                priority = (mob == targetEnemy) and 0 or 1,
            }
        end
    end
    for _, e in ipairs(FA.snapshot()) do add(e.model) end
    if typeof(targetEnemy) == "Instance" and targetEnemy.Parent then add(targetEnemy) end

    table.sort(candidates, function(a, b)
        if a.priority ~= b.priority then return a.priority < b.priority end
        return a.dist < b.dist
    end)

    local result = {}
    local limit = math.min(getAttackLimit(), maxTargets or 20)
    for _, item in ipairs(candidates) do
        result[#result + 1] = item
        if #result >= limit then break end
    end
    local remaining = math.max(0, limit - #result)
    if remaining > 0 then
        for _, p in ipairs(FA.getPlayerTargets(playerPos, math.min(FA.maxPlayers, remaining))) do
            result[#result + 1] = p
        end
    end
    return result
end

function FA.fruitM1(tool, hrp, targetPos)
    if not tool then return false end
    local r = tool:FindFirstChild("LeftClickRemote")
    if not (r and r:IsA("RemoteEvent")) then return false end
    local dir = Vector3.new(0, -1, 0)
    if hrp and targetPos then
        local d = targetPos - hrp.Position
        local flat = Vector3.new(d.X, 0, d.Z)
        if flat.Magnitude > 0.01 then dir = (Vector3.new(0, -1, 0) + flat.Unit * 0.15).Unit end
    end
    return pcall(function() r:FireServer(dir, 1) end)
end

local gunState = {busy = false, lastShot = 0, status = "Chưa bắn", maxChecks = 4, range = 170, bulletSpeed = 350}
local gunRayParams = RaycastParams.new()
gunRayParams.FilterType = Enum.RaycastFilterType.Exclude

function FA.isGunTool(tool)
    if not tool then return false end
    local isGun = isMatchingWeaponType(tool, "Gun")
    if not isGun and selectedWeapon == "Gun" then
        isGun = not isMatchingWeaponType(tool, "Blox Fruit") or tool:FindFirstChild("RemoteFunctionShoot") ~= nil
    end
    return isGun
end

function FA.userOverHub()
    local gui = _G.MinhHubMenuGui
    if not gui or not gui.Parent then return false end
    local main = gui:FindFirstChild("MainFrame")
    return main ~= nil and main.Visible and gui.Enabled
end

local function gunAimPoint(mob, root, origin)
    local head = mob:FindFirstChild("Head")
    local aim = (head and head:IsA("BasePart") and head.Position) or (root.Position + Vector3.new(0, 1, 0))
    local dist = (aim - origin).Magnitude
    local vel = root.AssemblyLinearVelocity
    return aim + Vector3.new(vel.X, 0, vel.Z) * math.clamp(dist / gunState.bulletSpeed, 0, 0.5)
end

local function gunClearShot(cam, aim, char, mob)
    local origin = cam.CFrame.Position
    gunRayParams.FilterDescendantsInstances = {char}
    local hit = workspace:Raycast(origin, aim - origin, gunRayParams)
    if not hit then return true end
    if mob and hit.Instance:IsDescendantOf(mob) then return true end
    local enemies = workspace:FindFirstChild("Enemies")
    if enemies and hit.Instance:IsDescendantOf(enemies) then return true end
    return (hit.Position - aim).Magnitude < 5
end

local function gunPickTarget(cam, origin, char, targets)
    local cands, seen = {}, {}
    local function add(model, root)
        if not (model and root and root.Parent) or seen[model] then return end
        local hum = model:FindFirstChildOfClass("Humanoid")
        if not hum or hum.Health <= 0 then return end
        local d = (root.Position - origin).Magnitude
        if d > gunState.range then return end
        seen[model] = true
        cands[#cands + 1] = {model = model, root = root, key = d - ((model == targetEnemy) and 15 or 0)}
    end
    for _, t in ipairs(targets or {}) do add(t.model, t.hrp) end
    if typeof(targetEnemy) == "Instance" and targetEnemy.Parent then
        add(targetEnemy, targetEnemy:FindFirstChild("HumanoidRootPart"))
    end
    table.sort(cands, function(a, b) return a.key < b.key end)
    for i = 1, math.min(#cands, gunState.maxChecks) do
        local c = cands[i]
        local aim = gunAimPoint(c.model, c.root, origin)
        local v, on = cam:WorldToViewportPoint(aim)
        if on and v.Z > 0 and gunClearShot(cam, aim, char, c.model) then return c.model, aim end
    end
    return nil
end

local function gunShoot(tool, aim)
    local cam = workspace.CurrentCamera
    if not cam then return false end
    if okVIM and VirtualInputManager then
        local v = cam:WorldToViewportPoint(aim)
        local inset = 0
        pcall(function() inset = game:GetService("GuiService"):GetGuiInset().Y end)
        local back
        pcall(function() back = UserInputService:GetMouseLocation() end)
        pcall(function()
            VirtualInputManager:SendMouseMoveEvent(v.X, v.Y + inset, game)
            task.wait(0.03)
            VirtualInputManager:SendMouseButtonEvent(v.X, v.Y + inset, 0, true, game, 0)
            task.wait(0.02)
            VirtualInputManager:SendMouseButtonEvent(v.X, v.Y + inset, 0, false, game, 0)
            task.wait(0.02)
            if back then VirtualInputManager:SendMouseMoveEvent(back.X, back.Y, game) end
        end)
        return true
    end
    return pcall(function() tool:Activate() end)
end

function FA.gunM1(tool, hrp, targets)
    if not tool or not FA.isGunTool(tool) then return false end
    if FA.gunClickEnabled == false then return false end
    local char = LocalPlayer.Character
    local root = hrp or (char and char:FindFirstChild("HumanoidRootPart"))
    local cam = workspace.CurrentCamera
    if not root or not cam then return false end

    local now = os.clock()
    local interval = math.max(0.06, tonumber(FA.gunClickInterval) or 0.12)
    if gunState.busy or now - gunState.lastShot < interval then return true end
    if FA.userOverHub() then
        gunState.status = "Chuột đang ở menu - tạm ngừng bắn"
        return false
    end

    local mob, aim = gunPickTarget(cam, root.Position, char, targets)
    if not mob then
        gunState.status = "Không có mục tiêu trong tầm / tầm nhìn"
        return false
    end
    gunState.lastShot = now
    gunState.busy = true
    gunState.status = "Bắn " .. mob.Name
    task.spawn(function()
        pcall(gunShoot, tool, aim)
        gunState.busy = false
    end)
    return true
end

local function isFarmCombatActive()
    return autoFarmEnabled
        or _G.AutoFarmMobs
        or _G.AutoFarmBones
        or _G.AutoFarmKuri
        or _G.AutoFarmKatakuri
end

local function performFastAttack()
    local farmCombatActive = isFarmCombatActive()
    -- Khi đang farm, vẫn phải duy trì đánh kể cả khi Fast Attack độc lập bị tắt.
    if not fastAttackEnabled and not farmCombatActive then return end
    resolveCombatRemotes(false)
    -- FA.auto chỉ điều khiển Fast Attack độc lập; các chế độ farm tự bật đánh mục tiêu farm.
    if not (FA.auto or farmCombatActive or raidFarmEnabled() or RAID_FIXED.running) then return end

    local now = tick()
    if now - (FA._lastAt or 0) < FA.interval then return end
    FA._lastAt = now

    local char = LocalPlayer.Character
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    local hrp = char and char:FindFirstChild("HumanoidRootPart")
    if not hum or hum.Health <= 0 or not hrp then return end

    local targets = getAliveAttackTargets(getAttackLimit())
    if #targets == 0 then return end

    -- Đồng bộ lựa chọn vũ khí cho mọi luồng Fast Attack (không phụ thuộc tab farm nào).
    if type(equipSelectedWeapon) == "function" and now - (FA._weaponEquipAt or 0) >= 0.35 then
        FA._weaponEquipAt = now
        pcall(equipSelectedWeapon)
    end

    local tool = char:FindFirstChildOfClass("Tool")
    local aim = targets[1] and targets[1].hrp and targets[1].hrp.Position
    local fruitM1 = tool and FA.fruitM1(tool, hrp, aim)
    local isGun = FA.isGunTool(tool)
    local gunFired = false
    if tool and not fruitM1 and isGun then gunFired = FA.gunM1(tool, hrp, targets) end
    local hasCombatRemote = (RegisterHit ~= nil) or (THit ~= nil)

    if tool and not fruitM1 and not gunFired and not isGun and not hasCombatRemote
        and os.clock() - (FA._toolActivateAt or 0) >= 0.16 then
        FA._toolActivateAt = os.clock()
        pcall(function() tool:Activate() end)
    end
    if not tool and not hasCombatRemote and okVU and VirtualUser and os.clock() - (FA._vuAt or 0) > 0.18 then
        FA._vuAt = os.clock()
        pcall(function()
            VirtualUser:CaptureController()
            VirtualUser:ClickButton1(Vector2.new(800, 800))
        end)
    end

    local validTargets, pairList = {}, {}
    for _, t in ipairs(targets) do
        if t and t.model and t.model.Parent and t.hrp and t.hrp.Parent then
            validTargets[#validTargets + 1] = t
            pairList[#pairList + 1] = {t.model, t.hrp}
        end
    end
    if #validTargets == 0 then return end

    if RegisterHit then
        FA.sendHit(validTargets, pairList)
    elseif THit then
        for i = 1, math.min(#validTargets, getAttackLimit()) do
            local t = validTargets[i]
            pcall(function() THit:FireServer(t.hrp) end)
        end
    elseif RegisterAttack then
        pcall(function() RegisterAttack:FireServer(0) end)
    end
end

_G.MHSpawn(function()
    while true do
        task.wait(FA.interval)
        if fastAttackEnabled or isFarmCombatActive() or raidFarmEnabled() or RAID_FIXED.running then pcall(performFastAttack) end
    end
end)

-- =========================================================
-- HAKI / RACE / OBSERVATION
-- =========================================================
local function autoHaki()
    local character = LocalPlayer.Character
    if character and not character:FindFirstChild("HasBuso") then
        local commF = getCommF()
        if commF then pcall(function() commF:InvokeServer("Buso") end) end
    end
end

local obsState = {on = false, lastTry = 0, attempts = 0, busy = false, pressedE = false, char = nil}
Q.OBS_NAMES = {
    ken = true, kenactive = true, kenon = true, kenhaki = true,
    observation = true, observationhaki = true, observationactive = true,
    instinct = true, instincthaki = true,
}

local function obsNameHit(n)
    return Q.OBS_NAMES[(tostring(n):lower():gsub("[%s_%-]", ""))] == true
end

local function scanObservation()
    local char = LocalPlayer.Character
    if char then
        for _, v in ipairs(char:GetChildren()) do
            if obsNameHit(v.Name) then return true end
        end
    end
    local pg = LocalPlayer:FindFirstChildOfClass("PlayerGui")
    if pg then
        for _, v in ipairs(pg:GetDescendants()) do
            if v:IsA("GuiObject") and obsNameHit(v.Name) and v.Visible then return true end
        end
    end
    return false
end

local function pressE()
    if okVIM and VirtualInputManager then
        pcall(function()
            VirtualInputManager:SendKeyEvent(true, Enum.KeyCode.E, false, game)
            task.wait(0.1)
            VirtualInputManager:SendKeyEvent(false, Enum.KeyCode.E, false, game)
        end)
    end
end

local function ensureObservation()
    local char = LocalPlayer.Character
    if not char or not char:FindFirstChildOfClass("Humanoid") then return end
    if obsState.char ~= char then
        obsState.char = char
        obsState.attempts = 0
        obsState.pressedE = false
        obsState.lastTry = 0
    end
    if scanObservation() then obsState.on = true return end
    obsState.on = false
    if obsState.busy or tick() - obsState.lastTry < 3 then return end
    obsState.lastTry = tick()
    obsState.busy = true
    _G.MHSpawn(function()
        obsState.attempts = obsState.attempts + 1
        local remotes = ReplicatedStorage:FindFirstChild("Remotes")
        local commE = remotes and remotes:FindFirstChild("CommE")
        if commE then pcall(function() commE:FireServer("Ken", true) end) end
        task.wait(0.8)
        if not scanObservation() and not obsState.pressedE and obsState.attempts >= 3 then
            obsState.pressedE = true
            pressE()
            task.wait(1)
        end
        obsState.busy = false
    end)
end

LocalPlayer.CharacterAdded:Connect(function()
    obsState.lastTry = 0
    task.delay(1.5, function()
        if autoObservationEnabled then pcall(ensureObservation) end
    end)
end)

_G.MHSpawn(function()
    task.wait(1)
    local lastHaki, lastV3, lastV4 = 0, 0, 0
    while true do
        task.wait(0.75)
        pcall(function()
            local nowT = tick()
            if autoHakiEnabled and nowT - lastHaki >= 3 then lastHaki = nowT autoHaki() end
            if autoObservationEnabled then ensureObservation() end
            if autoRaceV3Enabled and nowT - lastV3 >= 5 then
                lastV3 = nowT
                local commF = getCommF()
                if commF then pcall(function() commF:InvokeServer("ActivateAbility") end) end
                if okVIM and VirtualInputManager then
                    VirtualInputManager:SendKeyEvent(true, Enum.KeyCode.T, false, game)
                    task.wait(0.05)
                    VirtualInputManager:SendKeyEvent(false, Enum.KeyCode.T, false, game)
                end
            end
            if autoRaceV4Enabled and okVIM and VirtualInputManager and nowT - lastV4 >= 5 then
                lastV4 = nowT
                VirtualInputManager:SendKeyEvent(true, Enum.KeyCode.Y, false, game)
                task.wait(0.05)
                VirtualInputManager:SendKeyEvent(false, Enum.KeyCode.Y, false, game)
            end
        end)
    end
end)

-- =========================================================
-- NOCLIP + CHỐNG RƠI
-- =========================================================
Q.NOCLIP = {on = false, orig = setmetatable({}, {__mode = "k"}), parts = {}, char = nil, at = 0}
do
    local nc = Q.NOCLIP
    -- Không bật Noclip tổng quát từ cấu hình của main; Raid tự quản lý collision riêng.

    function nc.restore()
        for part in pairs(nc.orig) do
            if part.Parent then pcall(function() part.CanCollide = true end) end
        end
        table.clear(nc.orig)
    end

    RunService.Stepped:Connect(function()
        local char = LocalPlayer.Character
        if not char then return end
        if not nc.on then
            if next(nc.orig) then nc.restore() end
            return
        end
        if nc.char ~= char or tick() - nc.at > 0.5 then
            nc.char, nc.at, nc.parts = char, tick(), {}
            for _, p in ipairs(char:GetDescendants()) do
                if p:IsA("BasePart") then nc.parts[#nc.parts + 1] = p end
            end
        end
        for _, p in ipairs(nc.parts) do
            if p.Parent and p.CanCollide then
                nc.orig[p] = true
                p.CanCollide = false
            end
        end
    end)
end

RunService.Stepped:Connect(function()
    local char = LocalPlayer.Character
    local hrp = char and char:FindFirstChild("HumanoidRootPart")
    if not hrp then return end
    local active = RAID_FIXED.running or RAID_FIXED.noclipEnabled or RAID_FIXED.flying or raidFarmEnabled() or (_G.__FlyN or 0) > 0
    local bv = hrp:FindFirstChild("FarmAntiFall")
    if active then
        if not bv then
            bv = Instance.new("BodyVelocity")
            bv.Name = "FarmAntiFall"
            bv.MaxForce = Vector3.new(0, 1e6, 0)
            bv.Velocity = Vector3.zero
            bv.Parent = hrp
        end
        local hum = char:FindFirstChildOfClass("Humanoid")
        if hum and hum.Health > 0 then
            if hum.PlatformStand then hum.PlatformStand = false end
            if hum.Sit then hum.Sit = false end
            local st = hum:GetState()
            if st == Enum.HumanoidStateType.FallingDown or st == Enum.HumanoidStateType.Ragdoll
                or st == Enum.HumanoidStateType.Physics then
                pcall(function() hum:ChangeState(Enum.HumanoidStateType.GettingUp) end)
            end
            local cf = hrp.CFrame
            if cf.UpVector.Y < 0.98 then
                local look = cf.LookVector
                local flat = Vector3.new(look.X, 0, look.Z)
                if flat.Magnitude < 0.1 then
                    local r = cf.RightVector
                    flat = Vector3.new(-r.Z, 0, r.X)
                end
                if flat.Magnitude > 1e-3 then
                    hrp.CFrame = CFrame.lookAt(cf.Position, cf.Position + flat.Unit)
                    hrp.AssemblyAngularVelocity = Vector3.zero
                end
            end
        end
    elseif bv then
        bv:Destroy()
    end
end)

LocalPlayer.CharacterAdded:Connect(function()
    FA.auto = fastAttackEnabled
    RAID_FIXED.session += 1
    farmSession = (farmSession or 0) + 1
    if type(stopFarmHeadLock) == "function" then stopFarmHeadLock() end
    cancelRaidFlight()
    setRaidHold(nil)
    setRaidNoclip(false)
    RAID_FIXED.running = false
    RAID_FIXED.entered = false
    RAID_FIXED.activeSince = nil
    RAID_FIXED.currentIsland = 0
    RAID_FIXED.stopAura()
    stopRaidPositionLock()
    targetEnemy = nil
    _G.__FlyN = _G.__FlyN or 0
    Q.CursedShipTransit = nil
end)



-- API dùng chung với giao diện chính trong code main.lua.
local bringEnabled = false
local bringMaxTargets = BRING_MAX_TARGETS
local addonApi = {}

function addonApi.setEspEnabled(value)
    ESP.enabled = value == true
    if not ESP.enabled then pcall(espClearAll) end
end

function addonApi.setEspOption(option, value)
    if option == "boxes" or option == "tracers" or option == "names" then
        ESP[option] = value == true
    end
end

function addonApi.setEspDistance(value)
    ESP.maxDistance = math.clamp(tonumber(value) or 4000, 100, 10000)
end

function addonApi.setBringEnabled(value)
    bringEnabled = value == true
    farmBringEnabled = bringEnabled
    _G.FarmBring = bringEnabled
end

function addonApi.getBringEnabled()
    return bringEnabled
end

function addonApi.setBringRadius(value)
    BRING_RADIUS = math.clamp(math.floor(tonumber(value) or 320), 50, 1200)
end

function addonApi.setBringMaxTargets(value)
    BRING_MAX_TARGETS = math.clamp(math.floor(tonumber(value) or 10), 1, 32)
    bringMaxTargets = BRING_MAX_TARGETS
end

function addonApi.bringAt(anchorPos, filterFn)
    if not bringEnabled then return {} end
    return farmBringMobs(anchorPos, BRING_RADIUS, filterFn, bringMaxTargets)
end

function addonApi.setAutoBuyChip(value)
    autoBuyChipEnabled = value == true
    _G.AutoBuyChip = autoBuyChipEnabled
end

function addonApi.setAutoStartRaid(value)
    autoStartRaidEnabled = value == true
    _G.StartRaid = autoStartRaidEnabled
end

function addonApi.setAutoRaid(value)
    autoRaidEnabled = value == true
    _G.Dungeon = autoRaidEnabled
    if autoRaidEnabled then
        RAID_FIXED.completed = false
        RAID_FIXED.awaitingExit = false
    else
        RAID_FIXED.session += 1
        RAID_FIXED.stopAura()
        stopRaidPositionLock()
        setRaidHold(nil)
        cancelRaidFlight()
        setRaidNoclip(false)
        restoreCharacterCollision()
        targetEnemy = nil
        stopAllFlying()
    end
end

function addonApi.setRaidKillAura(value)
    _G.RaidKillAura = value == true
    if not _G.RaidKillAura and RAID_FIXED then RAID_FIXED.stopAura() end
end

function addonApi.setRaidAuraIsland(value)
    _G.RaidKillAuraIsland = math.clamp(math.floor(tonumber(value) or 4), 1, 5)
end

function addonApi.setRaidHeight(value)
    RAID_FIXED.lockHeight = math.clamp(tonumber(value) or 22, 0, 100)
end

function addonApi.setAutoLawRaid(value)
    _G.AutoLawRaid = value == true
    if not _G.AutoLawRaid then
        targetEnemy = nil
        stopAllFlying()
    end
end

function addonApi.setChip(value)
    for _, chipName in ipairs(raidChipsList) do
        if chipName == value then
            selectedRaidChip = chipName
            _G.SelectChip = chipName
            return true
        end
    end
    return false
end

function addonApi.getChipList()
    return raidChipsList
end

function addonApi.getRaidStatus()
    return tostring(RAID_FIXED and RAID_FIXED.lastStatus or "Raid chưa khởi tạo")
end

function addonApi.getRaidState()
    return tostring(RAID_FIXED and RAID_FIXED.coordinatorState or "Idle")
end

function addonApi.setFastAttack(value)
    fastAttackEnabled = value == true
    FA.auto = fastAttackEnabled
end

function addonApi.stop()
    bringEnabled = false
    farmBringEnabled = false
    _G.FarmBring = false
    ESP.enabled = false
    pcall(espClearAll)
    autoBuyChipEnabled = false
    autoStartRaidEnabled = false
    autoRaidEnabled = false
    _G.AutoBuyChip = false
    _G.StartRaid = false
    _G.Dungeon = false
    _G.AutoLawRaid = false
    RAID_FIXED.session += 1
    pcall(function() RAID_FIXED.stopAura() end)
    pcall(stopRaidPositionLock)
    pcall(setRaidHold, nil)
    pcall(cancelRaidFlight)
    pcall(setRaidNoclip, false)
    pcall(restoreCharacterCollision)
    targetEnemy = nil
    pcall(stopAllFlying)
end

_G.MHBFAddon = addonApi
return addonApi

]===]
    local compiler = loadstring or load
    if type(compiler) == "function" then
        local compiled, compileErr = compiler(source)
        if compiled then
            local ok, result = pcall(compiled)
            if ok and type(result) == "table" then
                MHBFAddon = result
            else
                warn("[Minh Hub Add-on] Không khởi tạo được module BF: " .. tostring(result))
            end
        else
            warn("[Minh Hub Add-on] Lỗi biên dịch module BF: " .. tostring(compileErr))
        end
    else
        warn("[Minh Hub Add-on] Executor không hỗ trợ loadstring/load.")
    end
end

if MHBFAddon then
    local addonsPage = createTab("Addons", "A", false)

    local function addonSection(text, order)
        local card = Instance.new("Frame")
        card.Size = UDim2.new(1, 0, 0, 28)
        card.BackgroundColor3 = BANANA_SIDEBAR
        card.LayoutOrder = order
        card.Parent = addonsPage
        addCorner(card, 6)
        local label = Instance.new("TextLabel")
        label.Size = UDim2.new(1, -20, 1, 0)
        label.Position = UDim2.new(0, 10, 0, 0)
        label.BackgroundTransparency = 1
        label.Text = text
        label.TextColor3 = BANANA_YELLOW
        label.TextSize = 12
        label.Font = Enum.Font.GothamBold
        label.TextXAlignment = Enum.TextXAlignment.Left
        label.Parent = card
    end

    addonSection("ESP PLAYER", 1)
    createToggleFeature(addonsPage, "AddonESPEnabled", "ESP Player", "Bật/tắt đánh dấu người chơi khác", 2, false, function(v)
        MHBFAddon.setEspEnabled(v)
    end)
    createToggleFeature(addonsPage, "AddonESPBoxes", "ESP Box / Highlight", "Hiện khung viền quanh nhân vật", 3, true, function(v)
        MHBFAddon.setEspOption("boxes", v)
    end)
    createToggleFeature(addonsPage, "AddonESPTracers", "ESP Tracer", "Hiện đường chỉ tới người chơi", 4, true, function(v)
        MHBFAddon.setEspOption("tracers", v)
    end)
    createToggleFeature(addonsPage, "AddonESPNames", "ESP Name", "Hiện tên người chơi", 5, true, function(v)
        MHBFAddon.setEspOption("names", v)
    end)
    createInputFeature(addonsPage, "ESP Distance", 4000, 6, function(v)
        MHBFAddon.setEspDistance(v)
    end)

    addonSection("BRING MOBS", 10)
    createToggleFeature(addonsPage, "AddonBringMobs", "Bring Mobs", "Gom quái quanh mục tiêu trong lúc Auto Farm đang chạy", 11, false, function(v)
        MHBFAddon.setBringEnabled(v)
    end)
    createInputFeature(addonsPage, "Bring Radius", 320, 12, function(v)
        MHBFAddon.setBringRadius(v)
    end)
    createInputFeature(addonsPage, "Max Mobs / Tick", 10, 13, function(v)
        MHBFAddon.setBringMaxTargets(v)
    end)

    addonSection("RAID", 20)
    local chipNames = MHBFAddon.getChipList()
    local selectedChipIndex = 1
    local chipCard = Instance.new("Frame")
    chipCard.Size = UDim2.new(1, 0, 0, 38)
    chipCard.BackgroundColor3 = BANANA_CARD
    chipCard.LayoutOrder = 21
    chipCard.Parent = addonsPage
    addCorner(chipCard, 6)
    local chipLabel = Instance.new("TextLabel")
    chipLabel.Size = UDim2.new(0.5, 0, 1, 0)
    chipLabel.Position = UDim2.new(0, 12, 0, 0)
    chipLabel.BackgroundTransparency = 1
    chipLabel.Text = "Raid Chip"
    chipLabel.TextColor3 = Color3.fromRGB(255, 255, 255)
    chipLabel.TextSize = 12
    chipLabel.Font = Enum.Font.GothamMedium
    chipLabel.TextXAlignment = Enum.TextXAlignment.Left
    chipLabel.Parent = chipCard
    local chipButton = Instance.new("TextButton")
    chipButton.Size = UDim2.new(0, 130, 0, 26)
    chipButton.Position = UDim2.new(1, -142, 0.5, -13)
    chipButton.BackgroundColor3 = BANANA_SIDEBAR
    chipButton.TextColor3 = Color3.fromRGB(255, 255, 255)
    chipButton.TextSize = 12
    chipButton.Font = Enum.Font.GothamBold
    chipButton.Text = chipNames[selectedChipIndex]
    chipButton.Parent = chipCard
    addCorner(chipButton, 6)
    chipButton.MouseButton1Click:Connect(function()
        selectedChipIndex = (selectedChipIndex % #chipNames) + 1
        local chipName = chipNames[selectedChipIndex]
        chipButton.Text = chipName
        MHBFAddon.setChip(chipName)
    end)

    createToggleFeature(addonsPage, "AddonRaidBuyChip", "Auto Buy Chip", "Tự mua chip Raid đã chọn", 22, false, function(v)
        if v then
            for _, id in ipairs({"AutoFarmTargetToggle", "AutoFarmMaterialToggle", "AutoFarmBossToggle", "AutoEliteHunterToggle", "AutoFarmChestToggle", "AutoTyrantFarmToggle", "AutoTyrantSummonToggle", "AutoDoughKingToggle"}) do
                if toggleUpdateFuncs[id] then pcall(toggleUpdateFuncs[id], false) end
            end
        end
        MHBFAddon.setAutoBuyChip(v)
    end)
    createToggleFeature(addonsPage, "AddonRaidStart", "Auto Start Raid", "Có chip thì tự bắt đầu Raid", 23, false, function(v)
        if v then
            for _, id in ipairs({"AutoFarmTargetToggle", "AutoFarmMaterialToggle", "AutoFarmBossToggle", "AutoEliteHunterToggle", "AutoFarmChestToggle", "AutoTyrantFarmToggle", "AutoTyrantSummonToggle", "AutoDoughKingToggle"}) do
                if toggleUpdateFuncs[id] then pcall(toggleUpdateFuncs[id], false) end
            end
        end
        MHBFAddon.setAutoStartRaid(v)
    end)
    createToggleFeature(addonsPage, "AddonRaidFarm", "Auto Raid Farm", "Vào khu Raid rồi tự di chuyển và đánh các đảo", 24, false, function(v)
        if v then
            for _, id in ipairs({"AutoFarmTargetToggle", "AutoFarmMaterialToggle", "AutoFarmBossToggle", "AutoEliteHunterToggle", "AutoFarmChestToggle", "AutoTyrantFarmToggle", "AutoTyrantSummonToggle", "AutoDoughKingToggle"}) do
                if toggleUpdateFuncs[id] then pcall(toggleUpdateFuncs[id], false) end
            end
        end
        MHBFAddon.setAutoRaid(v)
    end)
    createToggleFeature(addonsPage, "AddonRaidAura", "Raid Kill Aura", "Gom quái theo cụm ở các đảo cuối Raid", 25, true, function(v)
        MHBFAddon.setRaidKillAura(v)
    end)
    createToggleFeature(addonsPage, "AddonLawRaid", "Auto Law Raid", "Tự đánh Order / Law tại Sea 2", 26, false, function(v)
        if v then
            for _, id in ipairs({"AutoFarmTargetToggle", "AutoFarmMaterialToggle", "AutoFarmBossToggle", "AutoEliteHunterToggle", "AutoFarmChestToggle", "AutoTyrantFarmToggle", "AutoTyrantSummonToggle", "AutoDoughKingToggle"}) do
                if toggleUpdateFuncs[id] then pcall(toggleUpdateFuncs[id], false) end
            end
        end
        MHBFAddon.setAutoLawRaid(v)
    end)
    createToggleFeature(addonsPage, "AddonRaidFastAttack", "Fast Attack", "Bật Fast Attack độc lập; Auto Raid vẫn tự đánh khi đang trong Raid", 27, false, function(v)
        MHBFAddon.setFastAttack(v)
    end)
    createInputFeature(addonsPage, "Raid Farm Height", 22, 28, function(v)
        MHBFAddon.setRaidHeight(v)
    end)
    createInputFeature(addonsPage, "Aura Start Island", 4, 29, function(v)
        MHBFAddon.setRaidAuraIsland(v)
    end)

    local raidStatusCard = Instance.new("Frame")
    raidStatusCard.Size = UDim2.new(1, 0, 0, 52)
    raidStatusCard.BackgroundColor3 = BANANA_CARD
    raidStatusCard.LayoutOrder = 30
    raidStatusCard.Parent = addonsPage
    addCorner(raidStatusCard, 6)
    addStroke(raidStatusCard, BANANA_CARD_BORDER, 1)
    local raidStatusLabel = Instance.new("TextLabel")
    raidStatusLabel.Size = UDim2.new(1, -20, 1, -8)
    raidStatusLabel.Position = UDim2.new(0, 10, 0, 4)
    raidStatusLabel.BackgroundTransparency = 1
    raidStatusLabel.TextColor3 = Color3.fromRGB(225, 225, 230)
    raidStatusLabel.TextSize = 11
    raidStatusLabel.Font = Enum.Font.Gotham
    raidStatusLabel.TextWrapped = true
    raidStatusLabel.TextXAlignment = Enum.TextXAlignment.Left
    raidStatusLabel.Parent = raidStatusCard
    _G.MHSpawn(function()
        while raidStatusLabel.Parent do
            raidStatusLabel.Text = "Raid: " .. MHBFAddon.getRaidState() .. "\n" .. MHBFAddon.getRaidStatus()
            task.wait(0.5)
        end
    end)

    -- Gắn Bring Mobs vào đúng mục tiêu của vòng Auto Farm chính trong main.lua.
    -- Nếu module chưa sẵn sàng ở frame đầu, vòng farm sẽ tự thử lại ở frame sau.
    _G.MHBringMobsAt = function(position, filterFn)
        if MHBFAddon and MHBFAddon.getBringEnabled() then
            return MHBFAddon.bringAt(position, filterFn)
        end
        return {}
    end
else
    warn("[Minh Hub] Add-on ESP / Raid / Bring Mobs chưa được khởi tạo; xem lỗi [Minh Hub Add-on] phía trên.")
end
end)()

_G.MinhHubReady = true
