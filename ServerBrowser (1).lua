-- Server Browser v4
-- Nút SV (hoặc RightShift): mở/ẩn menu. Nút HOP: đổi server nhanh.
-- Muốn menu tự mở lại sau khi đổi server: lưu file này thành "ServerBrowser.lua"
-- trong thư mục workspace của executor.

if not game:IsLoaded() then game.Loaded:Wait() end

local Players = game:GetService("Players")
local HttpService = game:GetService("HttpService")
local TeleportService = game:GetService("TeleportService")
local UIS = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local StarterGui = game:GetService("StarterGui")
local GuiService = game:GetService("GuiService")
local SoundService = game:GetService("SoundService")
local Lighting = game:GetService("Lighting")
local Stats = game:GetService("Stats")

local LP = Players.LocalPlayer
local PLACE = game.PlaceId
local GAME_MAX = Players.MaxPlayers
local FILE = "ServerBrowser_" .. PLACE .. ".json"
local SCRIPT_FILE = "ServerBrowser.lua"
local PER_PAGE = 20

-- Chạy lại script thì tắt bản cũ trước
local env = (getgenv and getgenv()) or _G
if env.ServerBrowserStop then pcall(env.ServerBrowserStop) end

-- ============================ Cài đặt và dữ liệu ============================
local cfg = {
	min = 1, max = GAME_MAX, ping = "low", sort = "asc", pages = 10,
	maxPing = 0, minFps = 0, hideFull = true, skipVisited = false, favFirst = true,
	autoScan = false, every = 30, autoJoin = false, retry = true, rejoin = false, autoRun = true,
	hopOver = 0, hopMinutes = 0, pingTarget = 120, pingTries = 8,
	notify = true, sound = true, joinNotify = false, antiAfk = false,
	fpsBoost = false, fpsCap = 0, theme = "gold", uiScale = 100, opacity = 100,
}
local DEFAULTS = {}
for k, v in pairs(cfg) do DEFAULTS[k] = v end

local data = {
	visited = {}, blocked = {}, favorites = {}, history = {}, profiles = {},
	hunt = { on = false }, hops = 0, lastJob = "",
}

local function save()
	pcall(function()
		local out = { cfg = cfg }
		for k, v in pairs(data) do out[k] = v end
		writefile(FILE, HttpService:JSONEncode(out))
	end)
end

pcall(function()
	if not isfile(FILE) then return end
	local saved = HttpService:JSONDecode(readfile(FILE))
	for k, v in pairs(saved.cfg or {}) do
		if cfg[k] ~= nil and type(v) == type(cfg[k]) then cfg[k] = v end
	end
	for k, v in pairs(data) do
		if type(saved[k]) == type(v) then data[k] = saved[k] end
	end
end)
cfg.min = math.clamp(cfg.min, 1, GAME_MAX)
cfg.max = math.clamp(cfg.max, cfg.min, GAME_MAX)

local function has(t, id)
	return table.find(t, id) ~= nil
end

local function drop(t, id)
	local i = table.find(t, id)
	if i then table.remove(t, i) end
end

local function remember(t, id)
	if id == "" or has(t, id) then return end
	table.insert(t, id)
	if #t > 200 then table.remove(t, 1) end
end

local function toSet(t)
	local set = {}
	for _, v in ipairs(t) do set[v] = true end
	return set
end

local function addHistory(id)
	if id == "" then return end
	for i = #data.history, 1, -1 do
		if data.history[i].id == id then table.remove(data.history, i) end
	end
	table.insert(data.history, 1, { id = id, t = os.date("%d/%m %H:%M") })
	while #data.history > 30 do table.remove(data.history) end
end

remember(data.visited, game.JobId)
addHistory(game.JobId)
if data.lastJob ~= game.JobId then
	data.lastJob = game.JobId
	data.hops = data.hops + 1
end
save()

local httpRequest = request or http_request or (syn and syn.request) or (http and http.request)

local function httpGet(url)
	if httpRequest then
		local ok, res = pcall(httpRequest, { Url = url, Method = "GET" })
		if ok and res and res.StatusCode == 200 then return res.Body end
	end
	return game:HttpGet(url)
end

-- ============================ Trạng thái ============================
local alive, scanning, stopScan, teleporting, canRetry = true, false, false, false, false
local results, shown, seenBefore = {}, {}, nil
local listPage, tries, attempt, lastAttemptAt = 1, 0, 0, -100
local hunting, huntRun, watchId, lastJoin = false, 0, nil, nil
local startedAt, timerFrom, lastTimer = os.clock(), os.clock(), cfg.hopMinutes
local frames, fps = 0, 0
local connections, refreshers = {}, {}

local function connect(signal, fn)
	local c = signal:Connect(fn)
	table.insert(connections, c)
	return c
end

-- ============================ Khung giao diện ============================
local BG = Color3.fromRGB(20, 20, 24)
local CARD = Color3.fromRGB(32, 32, 38)
local BTN = Color3.fromRGB(52, 52, 62)
local WHITE = Color3.fromRGB(235, 235, 240)
local THEMES = {
	gold = Color3.fromRGB(232, 214, 160), blue = Color3.fromRGB(120, 190, 255),
	green = Color3.fromRGB(130, 230, 160), pink = Color3.fromRGB(255, 150, 200),
	red = Color3.fromRGB(255, 125, 125), purple = Color3.fromRGB(190, 160, 255),
}
local ACCENT = THEMES[cfg.theme] or THEMES.gold

local function make(class, props, par)
	local o = Instance.new(class)
	for k, v in pairs(props) do o[k] = v end
	o.Parent = par
	return o
end

local function round(o)
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, o)
	return o
end

local function label(par, text, x, y, w, h)
	return make("TextLabel", {
		BackgroundTransparency = 1, Text = text, TextColor3 = WHITE,
		Font = Enum.Font.Gotham, TextSize = 12, TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(w, h),
	}, par)
end

local function button(par, text, x, y, w, h, fn)
	local b = round(make("TextButton", {
		Text = text, TextColor3 = WHITE, BackgroundColor3 = BTN, BorderSizePixel = 0,
		Font = Enum.Font.GothamBold, TextSize = 12,
		Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(w, h),
	}, par))
	b.Activated:Connect(fn)
	return b
end

local function paint(b, on)
	b.BackgroundColor3 = on and ACCENT or BTN
	b.TextColor3 = on and BG or WHITE
end

local function textbox(par, text, x, y, w, h)
	return round(make("TextBox", {
		Text = text, TextColor3 = ACCENT, BackgroundColor3 = BTN, BorderSizePixel = 0,
		Font = Enum.Font.GothamBold, TextSize = 12, ClearTextOnFocus = false,
		Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(w, h),
	}, par))
end

local function scroller(par, y, h)
	return make("ScrollingFrame", {
		BackgroundTransparency = 1, BorderSizePixel = 0, ScrollBarThickness = 5,
		Position = UDim2.fromOffset(0, y), Size = UDim2.fromOffset(450, h),
		CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
	}, par)
end

local function listLayout(par, padding)
	make("UIListLayout", { Padding = UDim.new(0, padding or 5), SortOrder = Enum.SortOrder.LayoutOrder }, par)
end

local function box(par, h, order, solid)
	local f = make("Frame", {
		BackgroundColor3 = CARD, BorderSizePixel = 0, BackgroundTransparency = solid and 0 or 1,
		Size = UDim2.fromOffset(440, h), LayoutOrder = order,
	}, par)
	if solid then round(f) end
	return f
end

local function heading(par, text, order)
	local l = label(par, text, 0, 0, 440, 20)
	l.TextColor3, l.Font, l.LayoutOrder = ACCENT, Enum.Font.GothamBold, order
	return l
end

local function strip(par, order, items)
	local f = box(par, 30, order)
	local w = math.floor(440 / #items) - 3
	for i, item in ipairs(items) do
		button(f, item[1], (i - 1) * (w + 4), 1, w, 28, item[2])
	end
end

local function clear(f)
	for _, c in ipairs(f:GetChildren()) do
		if c:IsA("GuiObject") then c:Destroy() end
	end
end

local function pickParent()
	local ok, h = pcall(function() return gethui() end)
	if ok and h then return h end
	local okCore, core = pcall(function()
		local c = game:GetService("CoreGui")
		local test = Instance.new("ScreenGui")
		test.Parent = c
		test:Destroy()
		return c
	end)
	if okCore then return core end
	return LP:WaitForChild("PlayerGui")
end

local parent = pickParent()
local old = parent:FindFirstChild("ServerBrowserUI")
if old then old:Destroy() end

local gui = make("ScreenGui", {
	Name = "ServerBrowserUI", ResetOnSpawn = false, DisplayOrder = 999,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
}, parent)
local main = round(make("Frame", {
	BackgroundColor3 = BG, BorderSizePixel = 0, AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(560, 340), Active = true,
}, gui))
local scale = make("UIScale", {}, main)
local cam = workspace.CurrentCamera

local top = make("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 34), Active = true }, main)
label(top, "Server Browser v4", 12, 0, 150, 34).Font = Enum.Font.GothamBold
local live = label(top, "", 170, 0, 344, 34)
live.TextXAlignment = Enum.TextXAlignment.Right
button(top, "-", 524, 4, 28, 26, function() main.Visible = false end)

local statusBar = label(main, "", 102, 316, 450, 22)
statusBar.TextColor3, statusBar.TextTruncate = ACCENT, Enum.TextTruncate.AtEnd

-- ============================ Tiện ích ============================
local function say(text)
	statusBar.Text = text
end

local function notify(text)
	if not cfg.notify then return end
	pcall(function()
		StarterGui:SetCore("SendNotification", { Title = "Server Browser", Text = text, Duration = 4 })
	end)
end

local function ding()
	if not cfg.sound then return end
	pcall(function()
		local sound = Instance.new("Sound")
		sound.SoundId = "rbxasset://sounds/electronicpingshort.wav"
		sound.Parent = SoundService
		sound:Play()
		task.delay(3, function() sound:Destroy() end)
	end)
end

local function copy(text, what)
	local clip = setclipboard or toclipboard
	if clip and pcall(clip, text) then
		say("Đã copy " .. what)
	else
		say("Executor không hỗ trợ copy")
	end
end

local function realPing()
	local ok, v = pcall(function() return Stats.Network.ServerStatsItem["Data Ping"]:GetValue() end)
	if ok and type(v) == "number" and v > 0 then return v end
	ok, v = pcall(function() return LP:GetNetworkPing() * 1000 end)
	if ok and type(v) == "number" and v > 0 then return v end
	return nil
end

local function fmtTime(sec)
	sec = math.floor(sec)
	return string.format("%02d:%02d:%02d", math.floor(sec / 3600), math.floor(sec / 60) % 60, sec % 60)
end

local function score(s)
	local p = s.ping and math.clamp(100 - s.ping / 4, 0, 100) or 30
	local f = s.fps and math.clamp(s.fps, 0, 60) / 60 * 100 or 30
	return math.floor(p * 0.6 + f * 0.4)
end

local function pingText(s)
	return s.ping and (math.floor(s.ping) .. "ms") or "?"
end

local function fpsText(s)
	return s.fps and tostring(math.floor(s.fps)) or "?"
end

local function inviteLink(id)
	return "roblox://experiences/start?placeId=" .. PLACE .. "&gameInstanceId=" .. id
end

local function joinCommand(id)
	return string.format('game:GetService("TeleportService"):TeleportToPlaceInstance(%d, "%s", game:GetService("Players").LocalPlayer)', PLACE, id)
end

-- ============================ Teleport ============================
local function queueFunction()
	return queue_on_teleport or queueonteleport or (syn and syn.queue_on_teleport)
end

local function queueRerun()
	if env.ServerBrowserQueued or not cfg.autoRun then return end
	pcall(function()
		local queue = queueFunction()
		if queue and isfile(SCRIPT_FILE) then
			queue('loadstring(readfile("' .. SCRIPT_FILE .. '"))()')
			env.ServerBrowserQueued = true
		end
	end)
end

local function join(id, place, retryable)
	if teleporting or not id or id == "" then return false end
	place = place or PLACE
	teleporting, canRetry, lastJoin = true, retryable == true, id
	if watchId and watchId ~= id then watchId = nil end
	attempt = attempt + 1
	lastAttemptAt = os.clock()
	local mine = attempt
	say("Đang vào server...")
	if place == PLACE then
		remember(data.visited, id)
		addHistory(id)
		save()
	end
	queueRerun()
	local ok, err = pcall(function()
		TeleportService:TeleportToPlaceInstance(place, id, LP)
	end)
	if not ok then
		teleporting = false
		say("Lỗi: " .. tostring(err))
		return false
	end
	task.delay(12, function()
		if attempt == mine then teleporting = false end
	end)
	return true
end

-- ============================ Lọc và quét ============================
local function filter()
	local visited, blocked, fav = toSet(data.visited), toSet(data.blocked), toSet(data.favorites)
	shown = {}
	for _, s in ipairs(results) do
		local n = s.playing
		if n >= cfg.min and n <= cfg.max
			and not (cfg.hideFull and n >= s.maxPlayers)
			and not (cfg.skipVisited and visited[s.id])
			and not blocked[s.id]
			and (cfg.maxPing == 0 or (s.ping and s.ping <= cfg.maxPing))
			and (cfg.minFps == 0 or (s.fps and s.fps >= cfg.minFps)) then
			table.insert(shown, s)
		end
	end
	table.sort(shown, function(a, b)
		if cfg.favFirst then
			local x, y = fav[a.id] == true, fav[b.id] == true
			if x ~= y then return x end
		end
		if cfg.sort == "asc" or cfg.sort == "desc" then
			if a.playing ~= b.playing then
				if cfg.sort == "asc" then return a.playing < b.playing end
				return a.playing > b.playing
			end
		elseif cfg.sort == "fps" then
			local x, y = a.fps or -1, b.fps or -1
			if x ~= y then return x > y end
		elseif cfg.sort == "score" then
			local x, y = score(a), score(b)
			if x ~= y then return x > y end
		end
		if a.ping ~= b.ping then
			if not a.ping then return false end
			if not b.ping then return true end
			if cfg.ping == "low" then return a.ping < b.ping end
			return a.ping > b.ping
		end
		return a.id < b.id
	end)
end

-- Danh sách server còn chỗ, ưu tiên server chưa từng vào
local function openServers(accept)
	local visited = toSet(data.visited)
	local fresh, all = {}, {}
	for _, s in ipairs(shown) do
		if s.playing < s.maxPlayers and (not accept or accept(s)) then
			table.insert(all, s)
			if not visited[s.id] then table.insert(fresh, s) end
		end
	end
	return #fresh > 0 and fresh or all
end

local function joinPick(choose)
	local pool = openServers()
	if #pool == 0 then
		say("Chưa có server phù hợp, hãy quét trước")
		return
	end
	tries = 0
	join(choose(pool).id, nil, true)
end

local function joinBest()
	joinPick(function(pool) return pool[1] end)
end

local function joinRandom()
	joinPick(function(pool) return pool[math.random(#pool)] end)
end

local function joinEmptiest()
	joinPick(function(pool)
		local best = pool[1]
		for _, s in ipairs(pool) do
			if s.playing < best.playing then best = s end
		end
		return best
	end)
end

local render, scanBtn

local function fetch(url)
	for try = 1, 4 do
		if stopScan or not alive then return nil end
		local ok, body = pcall(function() return HttpService:JSONDecode(httpGet(url)) end)
		if ok and type(body) == "table" and body.data then return body end
		warn("[ServerBrowser]", body)
		if try < 4 then
			say("Tải lỗi hoặc bị giới hạn, thử lại " .. try .. "/3")
			task.wait(try * 3)
		end
	end
	return nil
end

local function scan(opts)
	opts = opts or {}
	if scanning then return false end
	scanning, stopScan, results, listPage = true, false, {}, 1
	scanBtn.Text = "DỪNG"
	render()
	local seen, cursor, failed = {}, "", false
	local order = opts.order or (cfg.sort == "desc" or cfg.min > GAME_MAX / 2) and "Desc" or "Asc"
	local pages = opts.pages or cfg.pages
	for p = 1, pages do
		if stopScan or not alive then break end
		say("Đang quét trang " .. p .. "/" .. pages .. " (" .. #results .. " server)")
		local url = string.format("https://games.roblox.com/v1/games/%d/servers/Public?sortOrder=%s&limit=100&excludeFullGames=%s&cursor=%s",
			PLACE, order, tostring(cfg.hideFull), HttpService:UrlEncode(cursor))
		local body = fetch(url)
		if not body then
			failed = not stopScan
			break
		end
		for _, s in ipairs(body.data) do
			if s.id ~= game.JobId and s.playing and s.maxPlayers and not seen[s.id] then
				seen[s.id] = true
				s.isNew = seenBefore ~= nil and not seenBefore[s.id]
				table.insert(results, s)
			end
		end
		render()
		cursor = body.nextPageCursor
		if type(cursor) ~= "string" then break end
		task.wait(0.5)
	end
	if #results > 0 then seenBefore = seen end
	scanning = false
	if not alive then return false end
	scanBtn.Text = "QUÉT"
	render()
	if failed then
		say("Quét dừng do lỗi, có " .. #results .. " server")
	elseif #results == 0 then
		say("Không có server nào")
	else
		say("Quét " .. #results .. " server, khớp bộ lọc " .. #shown)
	end
	return #results > 0
end

local function manualScan()
	if scanning then
		stopScan = true
		return
	end
	if scan() and not stopScan then
		if #shown > 0 then ding() end
		if cfg.autoJoin then joinBest() end
	end
end

local function hop(opts)
	opts = opts or {}
	if scanning or teleporting then
		say("Đang bận, thử lại sau")
		return false
	end
	say(opts.message or "Đang tìm server để đổi...")
	scan({ pages = math.min(cfg.pages, 3), order = opts.order })
	if not alive or stopScan then return false end
	local pool = openServers(opts.accept)
	if #pool == 0 then
		say("Không tìm được server phù hợp để đổi")
		return false
	end
	tries = 0
	local s = opts.random and pool[math.random(#pool)] or pool[1]
	return join(s.id, nil, true)
end

-- Canh server đầy: thử vào lại cho tới khi có chỗ
local function watch(id)
	watchId = id
	task.spawn(function()
		while alive and watchId == id do
			if not teleporting then join(id) end
			task.wait(8)
		end
	end)
	say("Đang canh slot, thử lại mỗi 8 giây (dừng ở tab Tự động)")
end

-- Săn theo bộ lọc: quét lặp đến khi có server khớp
local huntBtn
local function setHunting(on)
	hunting = on
	huntRun = huntRun + 1
	huntBtn.Text = on and "Đang săn... bấm để dừng" or "Bắt đầu săn theo bộ lọc"
	paint(huntBtn, on)
	if not on then return end
	local mine = huntRun
	task.spawn(function()
		while alive and huntRun == mine do
			if not scanning and not teleporting then
				scan()
				if huntRun ~= mine then break end
				if #openServers() > 0 then
					setHunting(false)
					ding()
					notify("Đã săn được server khớp bộ lọc")
					joinBest()
					break
				end
				say("Chưa có server khớp, quét lại sau 15 giây")
			end
			task.wait(15)
		end
	end)
end

-- Săn ping thật: đo ping của bạn sau khi vào, chưa đạt thì đổi server
local pingBtn, pingRunning = nil, false

local function paintPingHunt()
	pingBtn.Text = data.hunt.on and "Đang săn ping... bấm để dừng" or "Bắt đầu săn ping thật"
	paint(pingBtn, data.hunt.on)
end

local function stopPingHunt(message)
	data.hunt.on = false
	save()
	paintPingHunt()
	if message then
		say(message)
		notify(message)
	end
end

local function measurePing()
	local sum, n = 0, 0
	for _ = 1, 5 do
		task.wait(1)
		local p = realPing()
		if p then sum, n = sum + p, n + 1 end
	end
	return n > 0 and math.floor(sum / n) or nil
end

local function pingStep()
	if pingRunning then return end
	pingRunning = true
	say("Săn ping: chờ ping ổn định...")
	task.wait(8)
	local p = measurePing()
	pingRunning = false
	local h = data.hunt
	if not alive or not h.on then return end
	if not p then
		stopPingHunt("Không đo được ping, dừng săn")
		return
	end
	if not h.best or p < h.best then h.best, h.bestId = p, game.JobId end
	if p <= cfg.pingTarget then
		ding()
		stopPingHunt("Đạt ping " .. p .. " ms")
		return
	end
	h.tries = h.tries or 0
	if h.tries >= cfg.pingTries then
		if h.bestId ~= game.JobId then
			stopPingHunt("Hết lượt, quay lại server " .. h.best .. " ms")
			join(h.bestId)
		else
			stopPingHunt("Hết lượt, đây là server tốt nhất: " .. p .. " ms")
		end
		return
	end
	h.tries = h.tries + 1
	h.time = os.time()
	save()
	local message = "Ping " .. p .. " ms, đổi server lần " .. h.tries .. "/" .. cfg.pingTries
	notify(message)
	if not hop({ random = true, message = message }) and h.on then
		stopPingHunt("Không đổi được server, dừng săn ping")
	end
end

local function startPingHunt()
	data.hunt = { on = true, tries = 0, time = os.time() }
	save()
	paintPingHunt()
	task.spawn(pingStep)
end

-- ============================ Giảm lag, giao diện ============================
local boost = { on = false, off = {}, conn = nil, shadows = true }
local EFFECTS = { ParticleEmitter = true, Trail = true, Smoke = true, Fire = true, Sparkles = true }

local function dim(o)
	if EFFECTS[o.ClassName] and o.Enabled then
		o.Enabled = false
		table.insert(boost.off, o)
	end
end

local function setBoost(on)
	if on == boost.on then return end
	boost.on = on
	if on then
		boost.shadows = Lighting.GlobalShadows
		Lighting.GlobalShadows = false
		for _, o in ipairs(workspace:GetDescendants()) do pcall(dim, o) end
		boost.conn = workspace.DescendantAdded:Connect(function(o) pcall(dim, o) end)
	else
		if boost.conn then boost.conn:Disconnect() end
		Lighting.GlobalShadows = boost.shadows
		for _, o in ipairs(boost.off) do
			pcall(function() o.Enabled = true end)
		end
		boost.off = {}
	end
end

local cap = 0
local function applyTools()
	setBoost(cfg.fpsBoost)
	if cfg.fpsCap ~= cap then
		cap = cfg.fpsCap
		pcall(function() setfpscap(cap > 0 and cap or 60) end)
	end
end

local function applyLook()
	local new = THEMES[cfg.theme] or THEMES.gold
	if new ~= ACCENT then
		for _, o in ipairs(gui:GetDescendants()) do
			if o:IsA("GuiObject") then
				if o.BackgroundColor3 == ACCENT then o.BackgroundColor3 = new end
				if (o:IsA("TextLabel") or o:IsA("TextButton") or o:IsA("TextBox")) and o.TextColor3 == ACCENT then
					o.TextColor3 = new
				end
			end
		end
		ACCENT = new
	end
	local view = cam.ViewportSize
	scale.Scale = math.min(1, (view.X - 20) / 560, (view.Y - 60) / 340) * cfg.uiScale / 100
	main.BackgroundTransparency = 1 - cfg.opacity / 100
end
connect(cam:GetPropertyChangedSignal("ViewportSize"), applyLook)

local function changed()
	cfg.min = math.clamp(cfg.min, 1, GAME_MAX)
	cfg.max = math.clamp(cfg.max, cfg.min, GAME_MAX)
	if cfg.hopMinutes ~= lastTimer then
		lastTimer, timerFrom = cfg.hopMinutes, os.clock()
	end
	applyLook()
	applyTools()
	for _, refresh in ipairs(refreshers) do refresh() end
	listPage = 1
	save()
	render()
end

env.ServerBrowserStop = function()
	alive, stopScan, hunting, watchId = false, true, false, nil
	setBoost(false)
	for _, c in ipairs(connections) do pcall(function() c:Disconnect() end) end
	gui:Destroy()
end

-- Dựng form cài đặt trong một trang
local function form(page)
	local y, f = 0, {}
	local function take(h)
		local at = y
		y = y + h
		return at
	end
	function f.header(text)
		local l = label(page, text, 4, take(24), 430, 22)
		l.TextColor3, l.Font = ACCENT, Enum.Font.GothamBold
	end
	function f.note(text)
		local l = label(page, text, 4, take(36), 432, 34)
		l.TextWrapped, l.TextSize = true, 11
		return l
	end
	function f.number(title, key, lo, hi, step)
		local at = take(32)
		label(page, title, 4, at, 248, 28)
		local input
		local function set(v)
			cfg[key] = math.clamp(math.floor(v), lo, hi)
			if key == "min" and cfg.max < cfg.min then cfg.max = cfg.min end
			if key == "max" and cfg.min > cfg.max then cfg.min = cfg.max end
			changed()
		end
		button(page, "-", 256, at, 34, 28, function() set(cfg[key] - step) end)
		input = textbox(page, tostring(cfg[key]), 296, at, 76, 28)
		input.FocusLost:Connect(function() set(tonumber(input.Text) or cfg[key]) end)
		button(page, "+", 378, at, 34, 28, function() set(cfg[key] + step) end)
		table.insert(refreshers, function() input.Text = tostring(cfg[key]) end)
	end
	function f.choice(title, key, values, names)
		local at = take(32)
		label(page, title, 4, at, 248, 28)
		local function index()
			return table.find(values, cfg[key]) or 1
		end
		local b = button(page, names[index()], 256, at, 156, 28, function()
			cfg[key] = values[index() % #values + 1]
			changed()
		end)
		table.insert(refreshers, function() b.Text = names[index()] end)
		return b
	end
	function f.switch(title, key)
		local b = f.choice(title, key, { false, true }, { "TẮT", "BẬT" })
		paint(b, cfg[key])
		table.insert(refreshers, function() paint(b, cfg[key]) end)
	end
	function f.buttons(items)
		local at = take(34)
		local w = math.floor(436 / #items) - 4
		local made = {}
		for i, item in ipairs(items) do
			made[i] = button(page, item[1], 4 + (i - 1) * (w + 4), at, w, 28, item[2])
		end
		return made[1]
	end
	return f
end

-- ============================ Các tab ============================
local tabs, currentTab = {}, 1

local function showTab(index)
	currentTab = index
	for i, t in ipairs(tabs) do
		t.frame.Visible = i == index
		paint(t.button, i == index)
	end
	if tabs[index].onShow then task.spawn(tabs[index].onShow) end
end

local function addTab(title, scrolling, onShow)
	local index = #tabs + 1
	local frame
	if scrolling then
		frame = scroller(main, 36, 278)
	else
		frame = make("Frame", { BackgroundTransparency = 1, Size = UDim2.fromOffset(450, 278) }, main)
	end
	frame.Position = UDim2.fromOffset(102, 36)
	local b = button(main, title, 6, 36 + (index - 1) * 34, 90, 30, function() showTab(index) end)
	tabs[index] = { frame = frame, button = b, onShow = onShow }
	return frame
end

-- ---------- Tab 1: Quét ----------
local scanPage = addTab("Quét", false)
local scanBody = make("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 1, 0) }, scanPage)
local detail = make("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 1, 0), Visible = false }, scanPage)

scanBtn = button(scanBody, "QUÉT", 0, 0, 66, 28, manualScan)
button(scanBody, "Tốt nhất", 70, 0, 72, 28, joinBest)
button(scanBody, "Ngẫu nhiên", 146, 0, 82, 28, joinRandom)
button(scanBody, "Vắng nhất", 232, 0, 76, 28, joinEmptiest)
button(scanBody, "<", 316, 0, 30, 28, function()
	listPage = listPage - 1
	render()
end)
local pageText = label(scanBody, "1/1", 348, 0, 58, 28)
pageText.TextXAlignment = Enum.TextXAlignment.Center
button(scanBody, ">", 408, 0, 30, 28, function()
	listPage = listPage + 1
	render()
end)
local list = scroller(scanBody, 34, 244)
listLayout(list)

local function toggleFav(id)
	if has(data.favorites, id) then drop(data.favorites, id) else remember(data.favorites, id) end
	save()
	render()
end

local function block(id)
	remember(data.blocked, id)
	save()
	render()
	say("Đã chặn server")
end

local function showDetail(s)
	clear(detail)
	scanBody.Visible, detail.Visible = false, true
	local full = s.playing >= s.maxPlayers
	local text = label(detail, table.concat({
		string.format("Người chơi: %d/%d (còn trống %d)", s.playing, s.maxPlayers, math.max(0, s.maxPlayers - s.playing)),
		"Ping Roblox báo: " .. pingText(s) .. "     FPS server: " .. fpsText(s),
		"Điểm ước lượng: " .. score(s) .. "/100",
		"Yêu thích: " .. (has(data.favorites, s.id) and "có" or "không") .. "     Đã vào: " .. (has(data.visited, s.id) and "rồi" or "chưa"),
		"JobId: " .. s.id,
	}, "\n"), 4, 0, 440, 108)
	text.TextWrapped, text.TextYAlignment = true, Enum.TextYAlignment.Top

	local function back()
		detail.Visible, scanBody.Visible = false, true
		render()
	end
	local go = button(detail, full and "Canh slot rồi vào" or "JOIN server này", 4, 114, 214, 32, function()
		back()
		if full then
			watch(s.id)
		else
			tries = 0
			join(s.id, nil, true)
		end
	end)
	paint(go, true)
	button(detail, has(data.favorites, s.id) and "Bỏ yêu thích" or "★ Yêu thích", 224, 114, 214, 32, function()
		toggleFav(s.id)
		showDetail(s)
	end)
	button(detail, "Copy JobId", 4, 152, 141, 32, function() copy(s.id, "JobId") end)
	button(detail, "Copy link mời", 150, 152, 141, 32, function() copy(inviteLink(s.id), "link mời") end)
	button(detail, "Copy lệnh join", 296, 152, 142, 32, function() copy(joinCommand(s.id), "lệnh join") end)
	button(detail, "Chặn server này", 4, 190, 214, 32, function()
		block(s.id)
		back()
	end)
	button(detail, "Đóng", 224, 190, 214, 32, back)
end

render = function()
	filter()
	clear(list)
	local pages = math.max(1, math.ceil(#shown / PER_PAGE))
	listPage = math.clamp(listPage, 1, pages)
	pageText.Text = listPage .. "/" .. pages
	local visited, fav = toSet(data.visited), toSet(data.favorites)
	for i = (listPage - 1) * PER_PAGE + 1, math.min(listPage * PER_PAGE, #shown) do
		local s = shown[i]
		local row = box(list, 44, i, true)
		label(row, string.format("#%d  %d/%d người  %s  FPS %s", i, s.playing, s.maxPlayers, pingText(s), fpsText(s)), 8, 3, 222, 20)
		local tags = (fav[s.id] and "★ " or "") .. (s.isNew and "[MỚI] " or "") .. (visited[s.id] and "[đã vào] " or "")
		label(row, tags .. score(s) .. " điểm · ID " .. string.sub(s.id, 1, 8), 8, 23, 222, 18).TextSize = 10
		button(row, fav[s.id] and "★" or "☆", 232, 8, 28, 28, function() toggleFav(s.id) end)
		button(row, "i", 264, 8, 26, 28, function() showDetail(s) end)
		button(row, "COPY", 294, 8, 44, 28, function() copy(s.id, "JobId") end)
		button(row, "CHẶN", 342, 8, 42, 28, function() block(s.id) end)
		local full = s.playing >= s.maxPlayers
		local go = button(row, full and "CANH" or "JOIN", 388, 8, 48, 28, function()
			if full then
				watch(s.id)
			else
				tries = 0
				join(s.id, nil, true)
			end
		end)
		paint(go, true)
	end
end

-- ---------- Tab 2: Lọc ----------
local F = form(addTab("Lọc", true))

local function setRange(lo, hi)
	cfg.min, cfg.max = math.min(lo, GAME_MAX), math.min(hi, GAME_MAX)
	changed()
end

local PROFILE_KEYS = { "min", "max", "ping", "sort", "pages", "maxPing", "minFps", "hideFull", "skipVisited", "favFirst" }

local function saveProfile(i)
	local profile = {}
	for _, k in ipairs(PROFILE_KEYS) do profile[k] = cfg[k] end
	data.profiles["p" .. i] = profile
	save()
	say("Đã lưu mẫu " .. i)
end

local function loadProfile(i)
	local profile = data.profiles["p" .. i]
	if not profile then
		say("Mẫu " .. i .. " chưa lưu")
		return
	end
	for _, k in ipairs(PROFILE_KEYS) do
		if type(profile[k]) == type(cfg[k]) then cfg[k] = profile[k] end
	end
	changed()
	say("Đã dùng mẫu " .. i)
end

F.header("Số người trong server")
F.number("Tối thiểu", "min", 1, GAME_MAX, 1)
F.number("Tối đa", "max", 1, GAME_MAX, 1)
F.buttons({
	{ "Chỉ 1", function() setRange(1, 1) end },
	{ "1-3", function() setRange(1, 3) end },
	{ "1-6", function() setRange(1, 6) end },
	{ "Nửa SV", function() setRange(1, math.max(1, math.floor(GAME_MAX / 2))) end },
	{ "Tất cả", function() setRange(1, GAME_MAX) end },
})
F.header("Sắp xếp")
F.choice("Kiểu sắp xếp", "sort", { "asc", "desc", "ping", "fps", "score" },
	{ "Ít người trước", "Đông người trước", "Chỉ theo ping", "FPS cao trước", "Điểm cao trước" })
F.choice("Khi bằng nhau", "ping", { "low", "high" }, { "Ping thấp", "Ping cao" })
F.switch("Ghim yêu thích lên đầu", "favFirst")
F.header("Bộ lọc")
F.number("Ping tối đa (0 = không lọc)", "maxPing", 0, 2000, 50)
F.number("FPS tối thiểu (0 = không lọc)", "minFps", 0, 60, 5)
F.number("Số trang quét (100 SV/trang)", "pages", 1, 50, 1)
F.switch("Ẩn server đầy", "hideFull")
F.switch("Bỏ qua server đã vào", "skipVisited")
F.header("Mẫu bộ lọc")
for i = 1, 3 do
	F.buttons({
		{ "Lưu mẫu " .. i, function() saveProfile(i) end },
		{ "Dùng mẫu " .. i, function() loadProfile(i) end },
	})
end
F.note("Script người chơi không đọc được khu vực server. Muốn server gần, dùng Săn ping thật ở tab Tự động.")

-- ---------- Tab 3: Tự động ----------
local rerunNote
local function fileState()
	if not queueFunction() then return "Executor không hỗ trợ tự chạy lại. Hãy bỏ script vào thư mục autoexec." end
	local ok, found = pcall(function() return isfile(SCRIPT_FILE) end)
	if ok and found then return "Đã thấy ServerBrowser.lua, menu sẽ tự mở lại." end
	return "Chưa thấy file: lưu script thành ServerBrowser.lua trong thư mục workspace."
end

local A = form(addTab("Tự động", true, function() rerunNote.Text = fileState() end))
A.header("Săn server theo bộ lọc")
huntBtn = A.buttons({ { "Bắt đầu săn theo bộ lọc", function()
	if hunting then stopScan = true end
	setHunting(not hunting)
end } })
A.header("Săn ping thật (server gần bạn)")
A.number("Ping muốn đạt (ms)", "pingTarget", 20, 500, 10)
A.number("Số lần đổi tối đa", "pingTries", 1, 30, 1)
pingBtn = A.buttons({ { "Bắt đầu săn ping thật", function()
	if data.hunt.on then
		stopScan = true
		stopPingHunt("Đã dừng săn ping")
	else
		startPingHunt()
	end
end } })
A.note("Vào server, đo ping của bạn, chưa đạt thì đổi server. Nên bật tự mở lại menu ở cuối trang.")
A.header("Tự đổi server")
A.number("Đông hơn N người thì đổi (0 = tắt)", "hopOver", 0, GAME_MAX, 1)
A.number("Đổi sau N phút (0 = tắt)", "hopMinutes", 0, 240, 5)
A.header("Quét và join")
A.switch("Tự quét lại", "autoScan")
A.number("Quét lại sau (giây)", "every", 15, 600, 5)
A.switch("Quét xong tự vào tốt nhất", "autoJoin")
A.switch("Join lỗi thì thử server khác", "retry")
A.switch("Mất kết nối thì vào lại game", "rejoin")
A.buttons({ { "Dừng canh slot", function()
	watchId = nil
	say("Đã dừng canh slot")
end } })
A.header("Tự mở lại menu sau khi đổi server")
A.switch("Tự mở lại", "autoRun")
rerunNote = A.note(fileState())

-- ---------- Tab 4: Bạn bè ----------
local friendPage
local friendsBusy = false

local function loadFriends()
	if friendsBusy then return end
	friendsBusy = true
	say("Đang tải bạn bè...")
	local ok, friends = pcall(function()
		local okNew, res = pcall(function() return LP:GetFriendsOnlineAsync(200) end)
		if okNew then return res end
		return LP:GetFriendsOnline(200)
	end)
	friendsBusy = false
	if not alive then return end
	clear(friendPage)
	strip(friendPage, 1, { { "Làm mới", loadFriends } })
	if not ok then
		say("Không tải được danh sách bạn bè")
		return
	end
	local n = 0
	for _, f in ipairs(friends) do
		if f.PlaceId and f.GameId and f.GameId ~= "" then
			n = n + 1
			local row = box(friendPage, 40, n + 1, true)
			label(row, (f.DisplayName or f.UserName or "?") .. " (@" .. tostring(f.UserName) .. ")", 8, 2, 340, 18)
			local where = f.PlaceId == PLACE and "Đang chơi game này" or tostring(f.LastLocation or "Game khác")
			label(row, where, 8, 20, 340, 18).TextSize = 10
			if f.GameId == game.JobId then
				label(row, "cùng server", 362, 6, 74, 28)
			else
				button(row, "JOIN", 370, 6, 64, 28, function() join(f.GameId, f.PlaceId) end)
			end
		end
	end
	say(n > 0 and (n .. " bạn bè đang trong game") or "Không có bạn bè nào cho phép join lúc này")
end

friendPage = addTab("Bạn bè", true, loadFriends)
listLayout(friendPage)

-- ---------- Tab 5: Server này ----------
local info, playerBox
local friendCache = {}

local function drawPlayers()
	if not alive then return end
	clear(playerBox)
	for i, p in ipairs(Players:GetPlayers()) do
		local row = box(playerBox, 22, i, true)
		local name = p.DisplayName .. " (@" .. p.Name .. ")"
		local l = label(row, name .. (p == LP and "  - bạn" or ""), 8, 0, 424, 22)
		if p ~= LP then
			task.spawn(function()
				if friendCache[p.UserId] == nil then
					local ok, res = pcall(function() return LP:IsFriendsWith(p.UserId) end)
					friendCache[p.UserId] = ok and res == true
				end
				if friendCache[p.UserId] then l.Text = name .. "  [bạn bè]" end
			end)
		end
	end
end

local function updateInfo()
	local ping = realPing()
	local lines = {
		string.format("Người chơi: %d/%d    Ping thật: %s    FPS: %d", #Players:GetPlayers(), GAME_MAX,
			ping and math.floor(ping) .. " ms" or "?", fps),
		"Server đã chạy: " .. fmtTime(workspace.DistributedGameTime) .. "    Bạn ở đây: " .. fmtTime(os.clock() - startedAt),
		"PlaceId: " .. PLACE .. "    Bản game: " .. tostring(game.PlaceVersion),
		"JobId: " .. game.JobId,
	}
	if cfg.hopMinutes > 0 then
		table.insert(lines, "Đổi server sau: " .. fmtTime(math.max(0, cfg.hopMinutes * 60 - (os.clock() - timerFrom))))
	end
	info.Text = table.concat(lines, "\n")
end

local nowPage = addTab("Server này", true, function()
	updateInfo()
	drawPlayers()
end)
local nowTab = #tabs
listLayout(nowPage)
info = label(nowPage, "", 0, 0, 440, 80)
info.LayoutOrder, info.TextWrapped, info.TextYAlignment = 1, true, Enum.TextYAlignment.Top
strip(nowPage, 2, {
	{ "Copy JobId", function() copy(game.JobId, "JobId") end },
	{ "Copy link mời", function() copy(inviteLink(game.JobId), "link mời") end },
	{ "Copy lệnh join", function() copy(joinCommand(game.JobId), "lệnh join") end },
})
strip(nowPage, 3, {
	{ "Vào lại", function() join(game.JobId) end },
	{ "★ Yêu thích", function()
		remember(data.favorites, game.JobId)
		save()
		say("Đã thêm server này vào yêu thích")
	end },
	{ "Chặn server này", function() block(game.JobId) end },
})
local idRow = box(nowPage, 30, 4)
local jobBox = textbox(idRow, "", 0, 1, 330, 28)
jobBox.PlaceholderText = "Dán JobId hoặc link mời"
button(idRow, "Join ID", 334, 1, 106, 28, function()
	local id = string.match(jobBox.Text, "gameInstanceId=([%w%-]+)") or string.match(jobBox.Text, "%x+%-%x+%-%x+%-%x+%-%x+")
	if id then join(id) else say("JobId không hợp lệ") end
end)
heading(nowPage, "Người chơi trong server", 5)
playerBox = make("Frame", {
	BackgroundTransparency = 1, Size = UDim2.fromOffset(440, 0),
	AutomaticSize = Enum.AutomaticSize.Y, LayoutOrder = 6,
}, nowPage)
listLayout(playerBox, 3)

-- ---------- Tab 6: Đã lưu ----------
local savedPage

local function drawSaved()
	clear(savedPage)
	local order = 0
	local function nextOrder()
		order = order + 1
		return order
	end
	local function line(text, id, remove)
		local row = box(savedPage, 34, nextOrder(), true)
		label(row, text, 8, 0, 270, 34)
		if id ~= game.JobId then
			button(row, "JOIN", 286, 3, 50, 28, function() join(id) end)
		end
		button(row, "COPY", 340, 3, 50, 28, function() copy(id, "JobId") end)
		button(row, "X", 394, 3, 40, 28, remove)
	end
	heading(savedPage, "Yêu thích (" .. #data.favorites .. ")", nextOrder())
	for _, id in ipairs(data.favorites) do
		line("★ " .. string.sub(id, 1, 18) .. (id == game.JobId and " (đang ở)" or ""), id, function()
			drop(data.favorites, id)
			save()
			drawSaved()
		end)
	end
	heading(savedPage, "Lịch sử (" .. #data.history .. ")", nextOrder())
	for i, h in ipairs(data.history) do
		line(h.t .. "   " .. string.sub(h.id, 1, 13) .. (h.id == game.JobId and " (đang ở)" or ""), h.id, function()
			table.remove(data.history, i)
			save()
			drawSaved()
		end)
	end
	heading(savedPage, "Dọn dữ liệu (chặn: " .. #data.blocked .. ", đã vào: " .. #data.visited .. ")", nextOrder())
	local function wipe(key)
		data[key] = {}
		save()
		drawSaved()
		render()
	end
	strip(savedPage, nextOrder(), {
		{ "Xóa lịch sử", function() wipe("history") end },
		{ "Bỏ chặn hết", function() wipe("blocked") end },
		{ "Quên đã vào", function() wipe("visited") end },
		{ "Xóa yêu thích", function() wipe("favorites") end },
	})
end

savedPage = addTab("Đã lưu", true, drawSaved)
listLayout(savedPage)

-- ---------- Tab 7: Thống kê ----------
local statText, chart

local function drawStats()
	clear(chart)
	local lines = { "Số server đã ghé: " .. data.hops .. "    Thời gian ở đây: " .. fmtTime(os.clock() - startedAt) }
	if #results == 0 then
		table.insert(lines, "Chưa có dữ liệu, hãy bấm QUÉT trước.")
		statText.Text = table.concat(lines, "\n")
		return
	end
	local size = math.ceil(GAME_MAX / 20)
	local groups = math.ceil(GAME_MAX / size)
	local counts = {}
	for g = 1, groups do counts[g] = 0 end
	local players, full, new = 0, 0, 0
	local pingSum, pingN, low, high, fpsSum, fpsN = 0, 0, nil, nil, 0, 0
	for _, s in ipairs(results) do
		players = players + s.playing
		if s.playing >= s.maxPlayers then full = full + 1 end
		if s.isNew then new = new + 1 end
		if s.ping then
			pingSum, pingN = pingSum + s.ping, pingN + 1
			low = math.min(low or s.ping, s.ping)
			high = math.max(high or s.ping, s.ping)
		end
		if s.fps then fpsSum, fpsN = fpsSum + s.fps, fpsN + 1 end
		local g = math.clamp(math.ceil(s.playing / size), 1, groups)
		counts[g] = counts[g] + 1
	end
	table.insert(lines, "Đã quét: " .. #results .. " server    Khớp bộ lọc: " .. #shown)
	table.insert(lines, string.format("Tổng người: %d    Trung bình: %.1f người/server", players, players / #results))
	table.insert(lines, "Server đầy: " .. full .. "    Mới so với lần quét trước: " .. new)
	if pingN > 0 then
		table.insert(lines, string.format("Ping: thấp %d / TB %d / cao %d ms", math.floor(low), math.floor(pingSum / pingN), math.floor(high)))
	end
	if fpsN > 0 then table.insert(lines, string.format("FPS server trung bình: %.1f", fpsSum / fpsN)) end
	table.insert(lines, "Biểu đồ: số server theo số người")
	statText.Text = table.concat(lines, "\n")

	local most = 1
	for g = 1, groups do most = math.max(most, counts[g]) end
	local width = math.floor(440 / groups)
	for g = 1, groups do
		local x = (g - 1) * width
		local height = counts[g] > 0 and math.max(3, math.floor(counts[g] / most * 90)) or 0
		make("Frame", {
			BackgroundColor3 = ACCENT, BorderSizePixel = 0,
			Position = UDim2.fromOffset(x + 2, 104 - height), Size = UDim2.fromOffset(width - 4, height),
		}, chart)
		local count = label(chart, tostring(counts[g]), x, 90 - height, width, 14)
		local people = label(chart, tostring(math.min(g * size, GAME_MAX)), x, 108, width, 14)
		count.TextXAlignment, count.TextSize = Enum.TextXAlignment.Center, 10
		people.TextXAlignment, people.TextSize = Enum.TextXAlignment.Center, 10
	end
end

local statPage = addTab("Thống kê", true, drawStats)
statText = label(statPage, "", 4, 0, 440, 130)
statText.TextYAlignment = Enum.TextYAlignment.Top
chart = make("Frame", { BackgroundTransparency = 1, Position = UDim2.fromOffset(4, 134), Size = UDim2.fromOffset(440, 126) }, statPage)

-- ---------- Tab 8: Cài đặt ----------
local function exportList()
	if #shown == 0 then
		say("Chưa có server để xuất")
		return
	end
	local rows = { "nguoi,toi_da,ping,fps,job_id" }
	for _, s in ipairs(shown) do
		table.insert(rows, table.concat({ s.playing, s.maxPlayers, s.ping or "", s.fps and math.floor(s.fps) or "", s.id }, ","))
	end
	local name = "ServerList_" .. PLACE .. ".csv"
	local ok = pcall(function() writefile(name, table.concat(rows, "\n")) end)
	say(ok and ("Đã lưu " .. name) or "Executor không hỗ trợ ghi file")
end

local function copyTop()
	if #shown == 0 then
		say("Chưa có server để copy")
		return
	end
	local rows = {}
	for i = 1, math.min(10, #shown) do
		local s = shown[i]
		table.insert(rows, string.format("%d/%d | %s | %s", s.playing, s.maxPlayers, pingText(s), s.id))
	end
	copy(table.concat(rows, "\n"), "top " .. #rows)
end

local S = form(addTab("Cài đặt", true))
S.header("Giao diện")
S.choice("Màu", "theme", { "gold", "blue", "green", "pink", "red", "purple" },
	{ "Vàng", "Xanh dương", "Xanh lá", "Hồng", "Đỏ", "Tím" })
S.number("Cỡ menu (%)", "uiScale", 60, 130, 10)
S.number("Độ đậm nền (%)", "opacity", 50, 100, 10)
S.header("Thông báo")
S.switch("Thông báo", "notify")
S.switch("Âm báo khi tìm được", "sound")
S.switch("Báo khi có người vào/rời", "joinNotify")
S.header("Tiện ích")
S.switch("Chống treo máy (AFK)", "antiAfk")
S.switch("Giảm lag (tắt bóng, hiệu ứng)", "fpsBoost")
S.choice("Giới hạn FPS", "fpsCap", { 0, 30, 60, 120, 240 }, { "Mặc định", "30", "60", "120", "240" })
S.header("Dữ liệu")
S.buttons({ { "Xuất file CSV", exportList }, { "Copy top 10", copyTop } })
S.buttons({
	{ "Đặt lại cài đặt", function()
		for k, v in pairs(DEFAULTS) do cfg[k] = v end
		changed()
		say("Đã đặt lại cài đặt")
	end },
	{ "Tắt hẳn menu", function()
		data.hunt.on = false
		save()
		env.ServerBrowserStop()
	end },
})

-- ============================ Nút nổi và sự kiện ============================
local function floating(text, y, fn)
	button(gui, text, 10, y, 44, 40, fn).TextColor3 = ACCENT
end
floating("SV", 120, function() main.Visible = not main.Visible end)
floating("HOP", 166, function()
	notify("Đang tìm server để đổi...")
	hop()
end)

connect(UIS.InputBegan, function(i, typing)
	if not typing and i.KeyCode == Enum.KeyCode.RightShift then main.Visible = not main.Visible end
end)

local dragging, dragStart, startPos
top.InputBegan:Connect(function(i)
	if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
		dragging, dragStart, startPos = true, i.Position, main.Position
		i.Changed:Connect(function()
			if i.UserInputState == Enum.UserInputState.End then dragging = false end
		end)
	end
end)
connect(UIS.InputChanged, function(i)
	if dragging and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then
		local d = i.Position - dragStart
		main.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
	end
end)

connect(TeleportService.TeleportInitFailed, function(player, result, message)
	if player ~= LP then return end
	teleporting = false
	if watchId and lastJoin == watchId then
		if result == Enum.TeleportResult.GameEnded then
			watchId = nil
			say("Server đã đóng, ngừng canh")
		else
			say("Chưa vào được, đang canh tiếp...")
		end
		return
	end
	say("Join lỗi: " .. tostring(message))
	if not canRetry or not (cfg.retry or data.hunt.on) then return end
	if tries >= 5 then
		if data.hunt.on then stopPingHunt("Không vào được server nào, dừng săn ping") end
		return
	end
	tries = tries + 1
	local before = attempt
	task.wait(2)
	if not alive or attempt ~= before then return end
	local pool = openServers()
	if pool[1] then join(pool[1].id, nil, true) end
end)

connect(GuiService.ErrorMessageChanged, function()
	-- bỏ qua lỗi do chính lần join vừa bấm
	if not cfg.rejoin or os.clock() - lastAttemptAt < 30 then return end
	local ok, message = pcall(function() return GuiService:GetErrorMessage() end)
	if ok and message == "" then return end
	task.wait(5)
	if alive then
		queueRerun()
		pcall(function() TeleportService:Teleport(PLACE, LP) end)
	end
end)

connect(Players.PlayerAdded, function(p)
	if cfg.joinNotify then notify(p.DisplayName .. " vào server") end
	if currentTab == nowTab then drawPlayers() end
end)
connect(Players.PlayerRemoving, function(p)
	if cfg.joinNotify then notify(p.DisplayName .. " rời server") end
	task.delay(0.5, function()
		if alive and currentTab == nowTab then drawPlayers() end
	end)
end)

connect(LP.Idled, function()
	if not cfg.antiAfk then return end
	pcall(function()
		local user = game:GetService("VirtualUser")
		user:CaptureController()
		user:ClickButton2(Vector2.new())
	end)
end)

connect(RunService.RenderStepped, function() frames = frames + 1 end)

-- ============================ Vòng lặp nền ============================
task.spawn(function()
	local sinceScan, crowded, cooldown, last = 0, 0, 0, os.clock()
	while alive do
		task.wait(1)
		if not alive then break end
		local now = os.clock()
		fps = math.floor(frames / math.max(now - last, 0.001) + 0.5)
		frames, last = 0, now
		local ping = realPing()
		local count = #Players:GetPlayers()
		live.Text = string.format("Ping %s | FPS %d | %d/%d người", ping and math.floor(ping) .. "ms" or "?", fps, count, GAME_MAX)
		if currentTab == nowTab then updateInfo() end

		local busy = scanning or teleporting or hunting or watchId ~= nil or data.hunt.on
		cooldown = math.max(0, cooldown - 1)

		sinceScan = (cfg.autoScan and not busy) and sinceScan + 1 or 0
		if sinceScan >= cfg.every then
			sinceScan = 0
			task.spawn(manualScan)
		end

		crowded = (cfg.hopOver > 0 and count > cfg.hopOver and not busy) and crowded + 1 or 0
		if crowded >= 10 and cooldown == 0 then
			crowded, cooldown = 0, 60
			local limit = cfg.hopOver
			task.spawn(hop, {
				order = "Asc", message = "Server đông hơn " .. limit .. " người, đang đổi...",
				accept = function(s) return s.playing < limit end,
			})
		end

		if cfg.hopMinutes > 0 and not busy and now - timerFrom >= cfg.hopMinutes * 60 then
			timerFrom = now
			task.spawn(hop, { message = "Hết giờ hẹn, đang đổi server..." })
		end
	end
end)

-- ============================ Khởi động ============================
changed()
showTab(1)
paintPingHunt()
say("Sẵn sàng. Bấm QUÉT để bắt đầu")
if data.hunt.on then
	if os.time() - (data.hunt.time or 0) < 180 then
		task.spawn(pingStep)
	else
		data.hunt.on = false
		save()
		paintPingHunt()
	end
end
