-- Вид с парковки: дальний ряд 1–3, средний 4–6, ближний 7–9.
-- Парковка на блок за клеткой 8, на высоте движения над жёрдочками.
-- Робот смотрит на клетку 8. МЭ-интерфейс рядом справа на высоте робота.
-- Сундук для готовых семян вплотную за парковкой на высоте робота.
-- Вакуумный сундук стоит вплотную над роботом, когда он на клетке 5.
-- Цель: собрать два семени резинового тростника GR=31, GA=31, RE=0 с разных клеток.
local component = require("component")
local computer = require("computer")
local event = require("event")
local ser = require("serialization")
local args = {...}
local mode, host = args[1] or "sensor", args[2]
local standalone = mode == "feed"
if standalone then mode = "sensor" end
local PORT, TAG, CROP = 19732, "ic2-genes-3x3-v1", "tecrop"
local BED_MAP = "/home/.stickyreed-beds"
local PARENTS = {5, 1, 3, 7, 9}
local CHILDREN = {2, 4, 6, 8}
local NEIGHBORS = {[2] = {1, 3, 5}, [4] = {1, 5, 7}, [6] = {3, 5, 9}, [8] = {5, 7, 9}}

local function connectedCrops()
  local addresses, live = {}, {}
  for address in component.list(CROP, true) do
    addresses[#addresses + 1] = address
    live[address] = true
  end
  return addresses, live
end

local function loadBedMap()
  local file = io.open(BED_MAP, "r")
  if not file then return end
  local last
  for line in file:lines() do
    local addresses, assigned = {}, {}
    local record = line:match("^(.*) %.$") or ""
    for address in record:gmatch("%S+") do
      if assigned[address] then break end
      addresses[#addresses + 1], assigned[address] = address, true
    end
    if #addresses == 9 and table.concat(addresses, " ") == record then last = addresses end
  end
  file:close()
  return last
end

local function saveBedMap(addresses)
  local file, reason = io.open(BED_MAP, "a")
  if not file then return nil, reason end
  -- Предыдущая запись остаётся доступной, если питание пропадёт посреди записи.
  local wrote, writeError = file:write("\n", table.concat(addresses, " "), " .\n")
  if wrote then wrote, writeError = file:flush() end
  file:close()
  if not wrote then return nil, writeError end
  return true
end

local function replaceOneCrop(addresses, assigned, live)
  local cell, replacement
  for i, address in ipairs(addresses) do
    if not live[address] then
      if cell then return false end
      cell = i
    end
  end
  if not cell then return false end

  for address in pairs(live) do
    if not assigned[address] then
      if replacement then return false end
      replacement = address
    end
  end
  if not replacement then return false end

  assigned[addresses[cell]] = nil
  addresses[cell], assigned[replacement] = replacement, true
  return true
end

if mode == "list" then
  local connected, live = connectedCrops()
  local addresses = loadBedMap()
  if addresses then
    local assigned = {}
    for _, address in ipairs(addresses) do assigned[address] = true end
    if replaceOneCrop(addresses, assigned, live) then
      local saved, reason = saveBedMap(addresses)
      if not saved then print("Не удалось сохранить привязку клеток: " .. tostring(reason)) end
    end
  else
    print("Для вывода по номерам клеток сначала запусти bind.")
  end

  for cell, address in ipairs(addresses or connected) do
    local label = addresses and ("%d %s"):format(cell, address) or address
    local ok, id, gr, ga, re = pcall(function()
      local crop = component.proxy(address)
      return crop.getID(), crop.getGrowth(), crop.getGain(), crop.getResistance()
    end)
    if ok then
      print(label, id, gr, ga, re)
    else
      print(label, "жёрдочки недоступны")
    end
  end
  return
end

if mode == "bind" then
  assert(#args == 1, "Использование: stickyreed bind")
  local crops = connectedCrops()
  assert(#crops == 9, "Сеть адаптеров должна показывать ровно девять tecrop")
  print("Щёлкай анализатором по адаптерам. В чате нажми на строку с адресом tecrop и вставь адрес сюда.")
  local addresses, assigned = {}, {}
  for _, cell in ipairs({1, 2, 3, 4, 6, 7, 8, 9}) do
    if cell == 4 then
      print("Для клетки 4 вынь МФУ из общего адаптера, чтобы анализатор показал только её tecrop.")
    end
    print(("Клетка %d. Вставь скопированный адрес и нажми Enter."):format(cell))
    repeat
      local input = io.read("*l")
      if not input then return end
      local prefix = input:match("^%s*(%S+)%s*$")
      local address = prefix and component.get(prefix, CROP)
      if address and component.type(address) == CROP and not assigned[address] then
        addresses[cell], assigned[address] = address, true
      else
        print("Нужен адрес tecrop, который ещё не привязан. Попробуй ещё раз.")
      end
    until addresses[cell]
    if cell == 4 then print("Верни МФУ на место. Клетку 5 ПК определит по оставшемуся адресу.") end
  end
  local current, live = connectedCrops()
  assert(#current == 9, "Проверь, что МФУ возвращено и все девять tecrop подключены")
  for address in pairs(assigned) do
    assert(live[address], "Сеть изменилась во время привязки. Запусти stickyreed bind снова.")
  end
  for _, address in ipairs(current) do
    if not assigned[address] then addresses[5] = address end
  end
  assert(saveBedMap(addresses))
  print("Привязка сохранена.")
  return
end

assert(mode == "sensor" or mode == "check" or mode == "run",
  "Режимы: list, bind, sensor [СТОРОНА], check [АДРЕС_МОДЕМА], run [АДРЕС_МОДЕМА [СТАДИЯ_REED [СТАДИЯ_STICKREED]]]")
local modem
if mode ~= "sensor" or (not standalone and component.list("modem", true)()) then
  modem = component.modem
end
if modem then modem.open(PORT) end

if mode == "sensor" then
  local explicitMap = not standalone and #args >= 10
  local useBedMap = explicitMap or modem ~= nil
  assert(#args <= 3 or (explicitMap and #args <= 12),
    "Укажи сторону и при необходимости адрес redstone. Для ручной привязки сначала укажи девять адресов tecrop.")
  local crops, live = connectedCrops()
  assert(#crops == 9 or (#crops == 8 and useBedMap and not explicitMap),
    "Нужно девять tecrop. С сохранённой привязкой можно восстановить одну отсутствующую клетку.")
  local addresses, assigned, savedMap = {}, {}, nil
  local function rememberBedMap()
    local mapping = table.concat(addresses, " ")
    if mapping == savedMap then return end
    local saved, reason = saveBedMap(addresses)
    if saved then
      savedMap = mapping
    else
      print("Не удалось сохранить привязку клеток: " .. tostring(reason))
    end
  end

  if useBedMap then
    local stored = loadBedMap()
    if stored then savedMap = table.concat(stored, " ") end
    if explicitMap then
      for i = 1, 9 do
        local address = assert(component.get(args[i + 1], CROP))
        assert(live[address] and not assigned[address], "Нужны девять разных адресов tecrop")
        addresses[i], assigned[address] = address, true
      end
      rememberBedMap()
    else
      addresses = assert(stored, "Сначала запусти stickyreed bind")
      local missing = 0
      for _, address in ipairs(addresses) do
        assigned[address] = true
        if not live[address] then missing = missing + 1 end
      end
      assert(missing <= 1, "Изменились адреса нескольких клеток. Запусти stickyreed bind снова.")
    end
  end

  local redstone, redstoneSide
  local sideArg, redstoneArg
  if explicitMap then
    sideArg, redstoneArg = args[11], args[12]
  else
    sideArg, redstoneArg = args[2], args[3]
    if not sideArg and (not modem or #args == 0) then sideArg = "back" end
  end
  if sideArg then
    redstoneSide = require("sides")[sideArg:lower()]
    assert(type(redstoneSide) == "number", "Укажи сторону выхода редстоуна, например back")
    local address
    if redstoneArg then
      address = assert(component.get(redstoneArg, "redstone"))
    else
      local outputs = component.list("redstone", true)
      address = assert(outputs(), "Установи карту редстоуна или подключи Redstone I/O")
      assert(not outputs(), "Подключено несколько компонентов redstone. Укажи адрес нужного.")
    end
    redstone = component.proxy(address)
    redstone.setOutput(redstoneSide, 0)
  end

  local function readCrop(address, full)
    local ok, crop = pcall(function()
      local p = component.proxy(address)
      local crop = {id = p.getID(), gr = p.getGrowth()}
      if full then
        crop.ga, crop.re = p.getGain(), p.getResistance()
        crop.size, crop.ex = p.getSize(), p.getWeedExStorage()
      end
      return crop
    end)
    return ok and crop or false
  end

  local function bedAddresses()
    local connected, active = connectedCrops()
    if not useBedMap then
      return #connected <= 9 and connected or {}
    end
    -- Во время восстановления робот меняет только одну клетку за раз.
    local changed = replaceOneCrop(addresses, assigned, active)
    if changed then rememberBedMap() end
    return addresses, changed
  end

  local nextWeedExCheck, weedExOutput = 0, 0
  local function updateWeedEx(beds)
    local qualifyingCell
    for i, crop in ipairs(beds) do
      if crop and crop.id and crop.id ~= "" and crop.id ~= "weed"
        and type(crop.gr) == "number" and crop.gr >= 21 then
        qualifyingCell = i
        break
      end
    end
    local output = qualifyingCell and 15 or 0
    if output ~= weedExOutput then
      redstone.setOutput(redstoneSide, output)
      weedExOutput = output
      if qualifyingCell then
        local location = useBedMap and ("клетка %d, "):format(qualifyingCell) or ""
        print(("Подача Weed-EX включена: %sGR=%d"):format(location, beds[qualifyingCell].gr))
      else
        print("Подача Weed-EX выключена")
      end
    end
    nextWeedExCheck = computer.uptime() + 1
  end

  local function serve()
    print("Режим sensor. Адрес компьютера: " .. computer.address())
    if modem then
      print("Адрес модема для робота: " .. modem.address)
    end
    local previous, idleAddresses, idleBeds
    while true do
      local timeout = redstone and math.max(0, nextWeedExCheck - computer.uptime()) or math.huge
      -- В OpenOS event.pull(0) не проверяет очередь, а computer.pullSignal(0) проверяет.
      local signal, dst, src, port, distance, tag, seq, cell = computer.pullSignal(timeout)
      if signal == "interrupted" then return end
      if modem and signal == "modem_message" and dst == modem.address and port == PORT
        and tag == TAG and type(seq) == "number" then
        if type(cell) ~= "number" or cell < 1 or cell > 9 or cell % 1 ~= 0 then cell = nil end
        local wired = distance == 0
        local data
        -- Копия того же запроса может прийти по кабелю и по радио.
        if previous and previous.src == src and previous.seq == seq and previous.wired ~= wired
          and previous.cell == cell and computer.uptime() - previous.sampledAt < 1 then
          data = previous.data
          previous = nil
        else
          local cropAddresses, changed = bedAddresses()
          if changed or not cell then idleAddresses, idleBeds = nil, nil end
          local beds = {}
          if cell then
            beds[cell] = readCrop(cropAddresses[cell], true)
          else
            for i, address in ipairs(cropAddresses) do beds[i] = readCrop(address, true) end
            if redstone then updateWeedEx(beds) end
          end
          data = ser.serialize(beds)
          previous = {src = src, seq = seq, cell = cell, wired = wired, sampledAt = computer.uptime(), data = data}
        end
        modem.send(src, PORT, TAG, seq, data)
      end
      if redstone and computer.uptime() >= nextWeedExCheck then
        -- Между клетками даём роботу возможность запросить полный снимок.
        if not idleAddresses then idleAddresses, idleBeds = bedAddresses(), {} end
        local i = #idleBeds + 1
        if idleAddresses[i] then idleBeds[i] = readCrop(idleAddresses[i], false) end
        if i >= #idleAddresses then
          updateWeedEx(idleBeds)
          idleAddresses, idleBeds = nil, nil
        end
      end
    end
  end

  local ok, reason = pcall(serve)
  if redstone then
    local reset, resetError = pcall(redstone.setOutput, redstoneSide, 0)
    if ok and not reset then error(resetError, 0) end
  end
  if not ok then error(reason, 0) end
  return
end

if not host or host == "" then
  local addresses, seen = {}, {}
  local probe = -math.random(1, 1000000000)
  for attempt = 1, 3 do
    local token = probe - attempt
    -- Достаточно прочитать одну клетку. На этот запрос ответит и прежний sensor.
    assert(modem.broadcast(PORT, TAG, token, 1), "Не удалось отправить запрос поиска ПК")
    local deadline = computer.uptime() + 2
    while computer.uptime() < deadline do
      local signal, dst, src, port, _, tag, seq, data = event.pull(deadline - computer.uptime())
      if signal == "interrupted" then error("Поиск ПК отменён", 0) end
      if not signal then break end
      if signal == "modem_message" and dst == modem.address and port == PORT
        and tag == TAG and seq == token and type(data) == "string" and not seen[src] then
        addresses[#addresses + 1], seen[src] = src, true
      end
    end
    if #addresses > 0 then break end
  end
  assert(#addresses > 0, "ПК не найден. Запусти stickyreed sensor и проверь модемы")
  host = addresses[1]
  if #addresses > 1 then
    table.sort(addresses)
    for i, address in ipairs(addresses) do print(i, address) end
    io.write("Номер ПК с адаптерами: ")
    local number = tonumber(io.read("*l"))
    host = assert(number and addresses[number], "Не выбран ПК с адаптерами")
  end
  print("ПК с адаптерами: " .. host)
end

local sequence, nextRequest = 0, 0
local function scan(cell)
  local delay = nextRequest - computer.uptime()
  if delay > 0 then os.sleep(delay) end
  for _ = 1, 3 do
    sequence = sequence + 1
    nextRequest = computer.uptime() + 0.5
    assert(modem.send(host, PORT, TAG, sequence, cell or 0), "Не удалось связаться с ПК")
    local deadline = computer.uptime() + 5
    while computer.uptime() < deadline do
      local _, dst, src, port, _, tag, seq, data =
        event.pull(deadline - computer.uptime(), "modem_message")
      if dst == modem.address and src == host and port == PORT and tag == TAG and seq == sequence then
        local beds = assert(ser.unserialize(data))
        if cell then return beds[cell] end
        return beds
      end
    end
  end
  error("ПК с адаптерами не ответил на три запроса")
end

if mode == "check" then
  local beds = scan()
  for i = 1, 9 do
    local p = beds[i]
    if p then
      print(("%d %s GR=%d GA=%d RE=%d стадия=%d Weed-EX=%d")
        :format(i, p.id == "" and "пусто" or p.id, p.gr, p.ga, p.re, p.size, p.ex))
    else
      print(i .. " жёрдочки недоступны")
    end
  end
  return
end

local robot = require("robot")
local sides = require("sides")
local inv = component.inventory_controller
local geo = component.geolyzer
local STICKS, SEED = "IC2:blockCrop", "IC2:itemCropSeed"
local TROWEL = "IC2:itemWeedingTrowel"
local AIR, FARMLAND, TALL_GRASS = "minecraft:air", "minecraft:farmland", "minecraft:tallgrass"
local HARVEST_SLOTS, RESERVED_SLOTS, STICK_STACKS, STICK_STACK_SIZE = 2, 3, 3, 64
local STICK_REFILL_AT = 8
local CHEST_CELL = 5
local CHEST_MISSING = "Поставь вакуумный сундук на один блок выше робота над клеткой 5"
local ME_FULL = "МЭ-интерфейс заполнен или не принимает предметы"
local RESULT_LOG = "/home/.stickyreed-results"
local row, col, facing = 4, 2, 0
local inventorySize = robot.inventorySize()
assert(inventorySize >= HARVEST_SLOTS + STICK_STACKS, "Нужно место для трёх стаков жёрдочек и двух пакетов семян")

-- Нулевое направление смотрит с парковки на клетку 8. Остальные идут по часовой стрелке.
local directions = {[0] = "к дальнему ряду", "вправо", "к парковке", "влево"}

local function moveStep(action, instruction, detect)
  for attempt = 1, 10 do
    local ok, reason = action()
    if ok then return end
    if detect and (not reason or reason == "impossible move") then
      local blocked, obstacle = detect()
      if blocked and obstacle then reason = obstacle end
    end
    if reason ~= "entity" or attempt == 10 then
      io.stderr:write(("%s: %s. Ряд %d, колонка %d, направление %s.\n")
        :format(instruction, reason or "причина неизвестна", row, col, directions[facing]))
      io.stderr:write("Перед повторным run верни робота на парковку лицом к клетке 8.\n")
      os.exit(1)
    end
    if attempt == 1 then print("Проход перекрыт игроком или мобом. Жду, пока он освободится.") end
    os.sleep(1)
  end
end

local function face(direction)
  local turns = (direction - facing) % 4
  if turns == 3 then
    moveStep(robot.turnLeft, "Поворот налево")
    facing = (facing + 3) % 4
  else
    for _ = 1, turns do
      moveStep(robot.turnRight, "Поворот направо")
      facing = (facing + 1) % 4
    end
  end
end

local function moveRow(target)
  if row == target then return end
  local step = target > row and 1 or -1
  face(step == 1 and 2 or 0)
  while row ~= target do
    moveStep(robot.forward, "Шаг вперёд", robot.detect)
    row = row + step
  end
end

local function moveCol(target)
  if col == target then return end
  local step = target > col and 1 or -1
  face(step == 1 and 1 or 3)
  while col ~= target do
    moveStep(robot.forward, "Шаг вперёд", robot.detect)
    col = col + step
  end
end

local function go(i)
  moveRow(math.floor((i - 1) / 3) + 1)
  moveCol((i - 1) % 3 + 1)
end

local function goHome(direction)
  moveCol(2)
  moveRow(4)
  face(direction or 0)
end

local function below()
  return assert(geo.analyze(sides.down), "Геолайзер не видит блок").name
end

local function isHoe(item)
  return item and item.name and item.name:match("^minecraft:%a+_hoe$") ~= nil
end

local function findItem(name, minimum)
  minimum = minimum or 1
  for i = 1, robot.inventorySize() do
    local s = robot.count(i) >= minimum and inv.getStackInInternalSlot(i)
    if s and s.name == name and s.size >= minimum then return i end
  end
end

local function withParkingInventory(direction, missing, action)
  goHome(direction)
  local ok, result = pcall(function()
    local slots = assert(inv.getInventorySize(sides.front), missing)
    return action(slots)
  end)
  face(0)
  assert(ok, result)
  return result
end

local function withInterface(action)
  return withParkingInventory(1, "Поставь МЭ-интерфейс справа от стартовой позиции робота", action)
end

local function deposit(slots, items, fullMessage)
  for _, item in ipairs(items) do
    robot.select(item.slot)
    local goal = robot.count() - item.count
    assert(goal >= 0, "Количество предметов в инвентаре изменилось")
    for attempt = 1, 3 do
      for slot = 1, slots do
        local remaining = robot.count() - goal
        if remaining == 0 then break end
        inv.dropIntoSlot(sides.front, slot, remaining)
      end
      if robot.count() == goal then break end
      if attempt < 3 then os.sleep(0.4) end
    end
    assert(robot.count() == goal, fullMessage)
  end
end

local function stash(items)
  withInterface(function(slots) deposit(slots, items, ME_FULL) end)
end

local function withResultChest(action)
  return withParkingInventory(2, "Поставь сундук для готовых семян вплотную за парковкой", action)
end

local function readResultSlots()
  local recorded = {}
  local file = io.open(RESULT_LOG, "r")
  if not file then return recorded end
  for line in file:lines() do
    local slot, cell = line:match("^(%d+) (%d+)$")
    slot, cell = tonumber(slot), tonumber(cell)
    if slot and slot > 0 and NEIGHBORS[cell] then recorded[slot] = cell end
  end
  file:close()
  return recorded
end

local function countResults(recorded, slots)
  local cells, count = {}, 0
  for slot, cell in pairs(recorded) do
    if slot <= slots and not cells[cell] then
      local item = inv.getStackInSlot(sides.front, slot)
      if item and item.name == SEED and item.size == 1 then
        cells[cell], count = true, count + 1
      end
    end
  end
  return cells, count
end

local function storeResultSeed(recorded, cell, packet)
  return withResultChest(function(slots)
    local cells, count = countResults(recorded, slots)
    if cells[cell] or count >= 2 then return count end
    local destination
    for slot = 1, slots do
      if not inv.getStackInSlot(sides.front, slot) then
        destination = slot
        break
      end
    end
    assert(destination, "В сундуке готовых семян нет пустого слота. Семя осталось у робота.")

    assert(robot.select(packet.slot) == packet.slot, "Не удалось выбрать слот готового семени")
    local before = robot.count(packet.slot)
    assert(before >= packet.count, "Пакет готового семени изменился в инвентаре")
    -- Сначала записываем происхождение. После перезапуска засчитываем только занятый слот.
    local file = assert(io.open(RESULT_LOG, "a"))
    local saved, reason = file:write(("\n%d %d\n"):format(destination, cell))
    if saved then saved, reason = file:flush() end
    file:close()
    assert(saved, "Не удалось сохранить клетку готового семени: " .. tostring(reason))
    recorded[destination] = cell

    inv.dropIntoSlot(sides.front, destination, 1)
    local item = inv.getStackInSlot(sides.front, destination)
    assert(robot.count(packet.slot) == before - 1 and item and item.name == SEED and item.size == 1,
      "Не удалось подтвердить, что одно готовое семя попало в сундук")
    packet.count = packet.count - 1
    print(("Готовое семя %d/2 с клетки %d в слоте %d сундука."):format(count + 1, cell, destination))
    return count + 1
  end)
end

local function freeSlots(limit)
  local slots, occupied = {}, nil
  for i = 1, inventorySize do
    if robot.count(i) == 0 then
      slots[#slots + 1] = i
      if #slots == limit then break end
    else
      occupied = occupied or i
    end
  end
  return slots, occupied
end

local function selectSlot(slot)
  assert(type(slot) == "number" and slot == math.floor(slot) and slot >= 1 and slot <= robot.inventorySize(),
    "Недопустимый слот робота: " .. tostring(slot))
  assert(robot.select(slot) == slot, "Не удалось выбрать слот робота " .. slot)
end

local lastSlotCounts
local function compactInventory()
  local counts = {}
  local changed = not lastSlotCounts
  for slot = 1, inventorySize do
    counts[slot] = robot.count(slot)
    if lastSlotCounts and counts[slot] ~= lastSlotCounts[slot] then changed = true end
  end
  if not changed then return end

  local partial = {}
  for slot = 1, inventorySize do
    local count = counts[slot]
    local item = count > 0 and count + robot.space(slot) > 1 and inv.getStackInInternalSlot(slot)
    if item and item.name ~= SEED then
      local targets = partial[item.name] or {}
      if #targets > 0 then
        robot.select(slot)
        for _, target in ipairs(targets) do
          local room = robot.space(target.slot)
          if room > 0 and item.damage == target.damage and robot.compareTo(target.slot, true) then
            robot.transferTo(target.slot, math.min(count, room))
            count = robot.count(slot)
            counts[slot], counts[target.slot] = count, robot.count(target.slot)
            if count == 0 then break end
          end
        end
      end
      if count > 0 and robot.space(slot) > 0 then
        targets[#targets + 1] = {slot = slot, damage = item.damage}
        partial[item.name] = targets
      end
    end
  end
  lastSlotCounts = counts
end

local function junkItems()
  local items = {}
  for slot = 1, inventorySize do
    local item = robot.count(slot) > 0 and inv.getStackInInternalSlot(slot)
    if item and item.name ~= STICKS and item.name ~= TROWEL and item.name ~= SEED and not isHoe(item) then
      items[#items + 1] = {slot = slot, count = item.size}
    end
  end
  return items
end

local function unloadJunk(force)
  if not force and #freeSlots(RESERVED_SLOTS) >= RESERVED_SLOTS then return false end
  local items = junkItems()
  if #items == 0 then return false end
  stash(items)
  return true
end

local function fillStickStack(slots, target)
  selectSlot(target)
  local initial = robot.count(target)
  local count = initial
  for attempt = 1, 3 do
    for slot = 1, slots do
      local item = inv.getStackInSlot(sides.front, slot)
      if item and item.name == STICKS and inv.suckFromSlot(sides.front, slot, STICK_STACK_SIZE - count) then
        local received = inv.getStackInInternalSlot(target)
        assert(received and received.name == STICKS and received.size > count, "Проверь, что выдал МЭ-интерфейс")
        count = received.size
        if count == STICK_STACK_SIZE then return count - initial end
      end
    end
    if attempt < 3 then os.sleep(0.4) end
  end
  error(("МЭ-интерфейс не пополнил жёрдочки в слоте %d: %d из %d. Проверь запас жёрдочек в интерфейсе.")
    :format(target, count, STICK_STACK_SIZE))
end

local function refillSticks()
  withInterface(function(slots)
    local full, partial = 0, {}
    for i = 1, inventorySize do
      local item = robot.count(i) > 0 and inv.getStackInInternalSlot(i)
      if item and item.name == STICKS then
        if item.size == STICK_STACK_SIZE then
          full = full + 1
        else
          partial[#partial + 1] = i
        end
      end
    end
    local missing = math.max(0, STICK_STACKS - full)
    local required = HARVEST_SLOTS + math.max(0, missing - #partial)
    local empty = freeSlots()
    if #empty < required then
      deposit(slots, junkItems(), ME_FULL)
      empty = freeSlots()
    end
    assert(#empty >= required, "Нужно место для трёх стаков жёрдочек и два свободных слота")
    local loaded = 0
    for i = 1, missing do
      loaded = loaded + fillStickStack(slots, partial[i] or empty[i - #partial])
    end
    if loaded > 0 then print(("Жёрдочки из МЭ: +%d"):format(loaded)) end
  end)
end

local function sticks(minimum)
  local slot = findItem(STICKS, minimum)
  if slot then return slot end
  refillSticks()
  return assert(findItem(STICKS, minimum), "В инвентаре не хватает жёрдочек после пополнения")
end

local function swapTool(slot)
  selectSlot(slot)
  local ok, swapped = pcall(inv.equip)
  assert(ok and swapped, "Не удалось обменять инструмент со слотом " .. slot .. ": " .. tostring(swapped))
end

local function equipTrowel()
  local trowelSlot = findItem(TROWEL)
  local slot = trowelSlot or freeSlots()[1] or 1
  swapTool(slot)
  local ok, tool = pcall(inv.getStackInInternalSlot, slot)
  if ok and trowelSlot and (not tool or tool.name == STICKS or tool.name == SEED or isHoe(tool)) then return end
  swapTool(slot)
  assert(ok, "Не удалось проверить инструмент в слоте " .. slot .. ": " .. tostring(tool))
  assert(tool and tool.name == TROWEL, "Положи лопатку в слот с ключом или оставь этот слот пустым и положи лопатку в инвентарь")
end

local function use(slot)
  local item = inv.getStackInInternalSlot(slot)
  assert(item and (item.name == STICKS or item.name == SEED or isHoe(item)),
    "В слоте " .. slot .. " нет жёрдочек, семян или мотыги")
  swapTool(slot)
  local ok, used, reason = pcall(robot.useDown, sides.down, false)
  swapTool(slot)
  if not ok then return false, used end
  return used, reason
end

local pendingRepair, missingSecondStick = {}, {}

local function completeSnapshot(beds)
  for i = 1, 9 do
    if not beds[i] then return false end
  end
  return true
end

local function findHoe()
  for slot = 1, inventorySize do
    if robot.count(slot) > 0 and isHoe(inv.getStackInInternalSlot(slot)) then return slot end
  end
end

local function placeFirstStick(slot)
  selectSlot(slot)
  local ok, placed = pcall(robot.placeDown, sides.down)
  if (ok and placed) or below() == STICKS then return true end
  return false, ok and "первая жёрдочка не поставлена" or placed
end

local function restoreBase(slot, block)
  if block == AIR or block == FARMLAND then
    local placed, reason = placeFirstStick(slot)
    if placed or block ~= AIR or below() ~= AIR then return placed, reason end
  elseif block ~= TALL_GRASS then
    return false, block
  end

  local hoe = findHoe()
  if not hoe then return false, "положи обычную мотыгу в инвентарь робота" end
  if block == TALL_GRASS then
    pcall(robot.swingDown, sides.down)
    if below() ~= AIR then return false, "не удалось убрать высокую траву" end
  end

  -- Мотыга достаёт до почвы через пустой блок на месте жёрдочки.
  local tilled = use(hoe)
  local placed, reason = placeFirstStick(slot)
  if placed or tilled then return placed, reason end
  return false, "не удалось вспахать землю мотыгой"
end

local function restoreSticks(i, slot, crossing)
  local block = below()
  if block ~= STICKS then
    if crossing then missingSecondStick[i] = true end
    local placed, reason = restoreBase(slot, block)
    if not placed then return false, reason end
  end
  if not crossing then return true end
  local count = robot.count(slot)
  local _, reason = use(slot)
  return robot.count(slot) == count - 1, reason or "вторая жёрдочка не поставлена"
end

local function repairCell(i, slot, removeWeed, planting)
  local crossing = NEIGHBORS[i] ~= nil
  local minimum = crossing and 2 or 1
  local reason
  for _ = 1, 3 do
    if not slot or robot.count(slot) < minimum then
      slot = sticks(minimum)
      go(i)
    end
    if removeWeed and below() == STICKS then
      local ok, used = pcall(robot.useDown, sides.down, false)
      if crossing and ok and used then missingSecondStick[i] = true end
    end
    local restored
    restored, reason = restoreSticks(i, slot, crossing)
    if restored and (crossing or not removeWeed or planting) then
      pendingRepair[i], missingSecondStick[i] = nil, nil
      return true
    end

    -- После удачного сбивания ставим жёрдочки сразу. Датчик нужен при отказе или проверке прополки.
    local current = below() == STICKS and scan(i)
    if current and current.id ~= "weed" then
      -- У целой пустой пары повторное применение жёрдочки ничего не расходует.
      if crossing and current.id == "" and not missingSecondStick[i] then restored = true end
      if restored or current.id ~= "" then
        pendingRepair[i], missingSecondStick[i] = nil, nil
        return restored
      end
    end
    removeWeed = current and current.id == "weed"
  end
  if not pendingRepair[i] then
    print(("Клетка %d: отложил восстановление (%s), проверю снова на следующем проходе.")
      :format(i, tostring(reason or "появился сорняк")))
  end
  pendingRepair[i] = true
  return false
end

local function clearWeed(i)
  go(i)
  local current = scan(i)
  if not current or current.id ~= "weed" then return false end
  return repairCell(i, nil, true)
end

local function seeds()
  local found = {}
  for i = 1, robot.inventorySize() do
    local item = robot.count(i) > 0 and inv.getStackInInternalSlot(i)
    if item and item.name == SEED then found[i] = item.size end
  end
  return found
end

local function addedSeeds(before)
  local found = {}
  local after = seeds()
  for slot = 1, inventorySize do
    local added = (after[slot] or 0) - (before[slot] or 0)
    if added > 0 then found[#found + 1] = {slot = slot, count = added} end
  end
  return found
end

local function chestStacks()
  if inv.getAllStacks then
    local ok, stacks = pcall(function()
      local snapshot = inv.getAllStacks(sides.up)
      return snapshot and snapshot.getAll()
    end)
    if ok and type(stacks) == "table" then
      -- В некоторых сборках снимок начинается с 0, а команды инвентаря всегда с 1.
      local offset = stacks[0] ~= nil and 1 or 0
      local slots, ordered = 0, {}
      for _ in pairs(stacks) do slots = slots + 1 end
      for slot = 1, slots do
        local item = stacks[slot - offset]
        if type(item) ~= "table" then break end
        ordered[slot] = item
      end
      if slots > 0 and #ordered == slots then return ordered end
    end
  end
  local stacks = {}
  for slot = 1, assert(inv.getInventorySize(sides.up), CHEST_MISSING) do
    stacks[slot] = inv.getStackInSlot(sides.up, slot) or false
  end
  return stacks
end

local function takeChestItems(wantSeeds)
  if not wantSeeds then unloadJunk() end
  go(CHEST_CELL)
  local emptied, wasEmpty, bags = true, true, {}
  for slot, stack in ipairs(chestStacks()) do
    local name = stack and stack.name
    if name then wasEmpty = false end
    -- Вакуумный сундук может изменить содержимое после снимка.
    local item = name and (name == SEED) == wantSeeds and inv.getStackInSlot(sides.up, slot)
    if item and (item.name == SEED) == wantSeeds then
      local empty, occupied = freeSlots(wantSeeds and 1 or nil)
      if wantSeeds and #empty == 0 then return false, bags end
      -- Семена кладём в пустой слот, чтобы они не смешивались с уже собранными.
      local destination = wantSeeds and empty[1] or occupied or empty[1]
      robot.select(destination)
      local moved = inv.suckFromSlot(sides.up, slot, item.size)
      local remaining = inv.getStackInSlot(sides.up, slot)
      assert(moved or not remaining or #empty == 0, "Робот не может забрать предметы снизу из вакуумного сундука")
      if wantSeeds and moved then
        local received = inv.getStackInInternalSlot(destination)
        assert(received and received.name == SEED, "Пакет семян не попал в выбранный пустой слот " .. destination)
        bags[#bags + 1] = {slot = destination, count = received.size}
      end
      if remaining and (remaining.name == SEED) == wantSeeds then emptied = false end
      if moved and not wantSeeds and unloadJunk() then go(CHEST_CELL) end
    end
  end
  return emptied, bags, wasEmpty
end

local function stashLooseSeeds()
  repeat
    local emptied, bags = takeChestItems(true)
    assert(emptied or #bags > 0, "Нужен свободный слот для семян из вакуумного сундука")
    if #bags > 0 then stash(bags) end
  until emptied
end

local function same(a, b)
  return a and b and a.id == b.id and a.gr == b.gr and a.ga == b.ga and a.re == b.re
end

local function sameSeedBatch(bags)
  robot.select(bags[1].slot)
  for i = 2, #bags do
    if not robot.compareTo(bags[i].slot, true) then return false end
  end
  return true
end

local function cutPlant(i, expected, minStage, crossing)
  local stickSlot = sticks(crossing and 2 or 1)
  go(i)
  if below() ~= STICKS then
    repairCell(i, stickSlot)
    return
  end
  local before = seeds()
  local current = scan(i)
  if not same(current, expected) or (minStage and current.size < minStage) then return nil end
  assert(current.id ~= "" and current.id ~= "weed", "Нельзя собрать эту клетку: " .. i)
  robot.select(stickSlot)
  local ok, swung = pcall(robot.swingDown, sides.down)
  if not ok or not swung then
    if below() ~= STICKS then repairCell(i, stickSlot) end
    return
  end
  if crossing then missingSecondStick[i] = true end
  return before, repairCell(i, stickSlot)
end

local function harvestChild(i, child, stage)
  -- В сундуке могли остаться семена снятых родителей.
  stashLooseSeeds()
  local before = cutPlant(i, child, stage, true)
  if not before then return nil end
  os.sleep(0.7)
  unloadJunk()
  local complete = takeChestItems(true)
  takeChestItems(false)
  -- Забираем семена, которые долетели до сундука во время выгрузки дропа.
  if complete then complete = takeChestItems(true) end
  return addedSeeds(before), complete
end

local function score(p)
  return math.min(p.gr, p.ga) * 4096 + (p.gr + p.ga) * 64 + p.ga * 2 + 2 - p.re
end

local REED, STICKREED = "reed", "stickreed"

local function cropKind(id)
  local name = id:lower():gsub("^ic2:", "")
  if name == "stickyreed" then return STICKREED end
  return name
end

local function matureStage(arg, default)
  if arg == nil then return default end
  local stage = tonumber(arg)
  assert(stage and stage >= 2 and stage == math.floor(stage), "Стадия зрелости должна быть целым числом от 2")
  return stage
end

local maturity = {[REED] = matureStage(args[3], 3), [STICKREED] = matureStage(args[4], 4)}

local function replacementGain(parent, child, waitForMaturity)
  if parent.id == "" or parent.id == "weed" then return score(child), true end
  local kind = cropKind(parent.id)
  local stage = maturity[kind]
  if not stage or parent.re > 2 or (not waitForMaturity and parent.size < stage) then return end
  local childKind = cropKind(child.id)
  local gain = score(child) - score(parent)
  if kind == childKind and gain > 0 then return gain, false end
  if childKind == STICKREED and kind == REED then
    local onePointBehind = child.re == parent.re and
      ((child.gr == parent.gr - 1 and child.ga == parent.ga) or
        (child.ga == parent.ga - 1 and child.gr == parent.gr))
    if gain >= 0 or onePointBehind then return gain, false end
  end
end

local function betterPlan(a, b)
  if not b then return true end
  if a.count ~= b.count then return a.count > b.count end
  if a.filled ~= b.filled then return a.filled > b.filled end
  if a.gain ~= b.gain then return a.gain > b.gain end
  return a.stickreed > b.stickreed
end

local function planReplacements(beds, candidates, waitForMaturity, tried)
  local best = {count = 0, filled = 0, gain = 0, stickreed = 0}
  local plans = {[0] = best}
  local lastMask = 2 ^ #PARENTS - 1
  for _, packet in ipairs(candidates) do
    local edges = {}
    local rubber = cropKind(packet.child.id) == STICKREED
    for position, i in ipairs(PARENTS) do
      local parent = beds[i]
      local gain, fills
      if parent and not pendingRepair[i] and (not tried or not tried[i]) then
        gain, fills = replacementGain(parent, packet.child, waitForMaturity)
      end
      if gain then
        local spreads = rubber and cropKind(parent.id) ~= STICKREED
        edges[#edges + 1] = {
          cell = i, parent = parent, bit = 2 ^ (position - 1), gain = gain,
          filled = fills and 1 or 0, stickreed = spreads and (i == CHEST_CELL and 2 or 1) or 0
        }
      end
    end
    if #edges > 0 then
      for _ = 1, math.min(packet.count, #edges) do
        -- У каждой маски свой набор клеток. Обратный обход расходует пакет только один раз.
        for mask = lastMask, 0, -1 do
          local plan = plans[mask]
          if plan then
            for _, edge in ipairs(edges) do
              if math.floor(mask / edge.bit) % 2 == 0 then
                local nextMask = mask + edge.bit
                local nextPlan = {
                  count = plan.count + 1, filled = plan.filled + edge.filled,
                  gain = plan.gain + edge.gain, stickreed = plan.stickreed + edge.stickreed,
                  packet = packet, edge = edge, previous = plan
                }
                if betterPlan(nextPlan, plans[nextMask]) then
                  plans[nextMask] = nextPlan
                  if betterPlan(nextPlan, best) then best = nextPlan end
                end
              end
            end
          end
        end
      end
    end
  end
  local moves = {}
  while best.edge do
    moves[#moves + 1] = best
    best = best.previous
  end
  return moves
end

local function checkBreeding(beds)
  for _, i in ipairs(PARENTS) do
    local p = beds[i]
    if p and p.id ~= "" and p.id ~= "weed" then
      assert(maturity[cropKind(p.id)] and p.re <= 2,
        "В родительской клетке " .. i .. " нужен сахарный или резиновый тростник с RE <= 2")
    end
  end
  for _, parents in pairs(NEIGHBORS) do
    local ready = 0
    for _, i in ipairs(parents) do
      if beds[i] and maturity[cropKind(beds[i].id)] then ready = ready + 1 end
    end
    if ready >= 2 then return true end
  end
  return false
end

local recordedResults = readResultSlots()
if next(recordedResults) then
  local count = withResultChest(function(slots)
    local _, saved = countResults(recordedResults, slots)
    return saved
  end)
  if count >= 2 then
    print("Готово: два пакета с резинового тростника 31/31/0 с разных клеток уже в сундуке.")
    return
  elseif count == 1 then
    print("В сундуке уже есть одно готовое семя. Ищу второе с другой клетки.")
  end
end

local start = scan()
local missingCell
for i = 1, 9 do
  if not start[i] then
    assert(not missingCell, "Не видны несколько клеток, проверь check и привязку")
    missingCell = i
  end
end
local parentsMissing = "Для начала посади хотя бы двух родителей рядом с одной клеткой скрещивания"
assert(checkBreeding(start) or missingCell, parentsMissing)
compactInventory()
equipTrowel()
refillSticks()
local chestSize, damagedCell
for i = 1, 9 do
  go(i)
  local block = below()
  if i == missingCell and (block == TALL_GRASS or block == AIR) then
    damagedCell = i
  else
    assert(block == STICKS, "Проверь высоту и положение робота, клетка " .. i)
  end
  if i == CHEST_CELL then chestSize = inv.getInventorySize(sides.up) end
end
local restored
if damagedCell and chestSize then
  go(damagedCell)
  restored = repairCell(damagedCell)
end
goHome()
assert(chestSize, CHEST_MISSING)
if missingCell then
  assert(not damagedCell or restored, "Не удалось восстановить клетку " .. missingCell)
  local beds = scan()
  assert(completeSnapshot(beds), "Не видна клетка " .. missingCell .. ", проверь check")
  assert(checkBreeding(beds), parentsMissing)
end

local function plantSeed(i, slot)
  local reason
  for _ = 1, 3 do
    if below() ~= STICKS and not repairCell(i, nil, false, true) then break end
    local before = robot.count(slot)
    local _, detail = use(slot)
    local consumed = before - robot.count(slot)
    if consumed ~= 0 then return consumed end
    reason = detail

    local current = scan(i)
    if current and current.id == "weed" then
      repairCell(i, nil, true, true)
    elseif current and current.id ~= "" then
      reason = "клетку заняло растение " .. current.id
      break
    end
  end
  print(("Клетка %d: отложил посадку из слота %d (%s)."):format(i, slot, tostring(reason or "попробую на следующем проходе")))
  return 0
end

local function replaceParent(i, parent, packet)
  local child = packet.child
  local current = scan(i)
  if not same(current, parent) then return end
  local seed = inv.getStackInInternalSlot(packet.slot)
  assert(seed and seed.name == SEED and seed.size >= packet.count, "Пакет семян изменился в слоте " .. packet.slot)
  local harvested
  if current.id == "weed" then
    go(i)
    if not repairCell(i, nil, true, true) then return end
  elseif current.id ~= "" then
    local stage = maturity[cropKind(parent.id)]
    local before, restored = cutPlant(i, parent, stage, false)
    if not before then return end
    if not restored then return addedSeeds(before) end
    -- Семена старого родителя из вакуумного сундука заберём после посадки.
    harvested = before
  end
  go(i)
  local consumed = plantSeed(i, packet.slot)
  local old = {}
  if harvested then
    harvested[packet.slot] = (harvested[packet.slot] or 0) - consumed
    old = addedSeeds(harvested)
  end
  if consumed == 0 then return old end

  local planted = scan(i)
  for _ = 1, 3 do
    if same(planted, child) then break end
    if planted and planted.id == "weed" then break end
    os.sleep(0.5)
    planted = scan(i)
  end
  if not planted or (consumed == 1 and (planted.id == "weed" or planted.id == "")) then
    assert(consumed == 1, "При посадке израсходовано неожиданное число пакетов в клетке " .. i)
    packet.count = packet.count - 1
    if not planted then
      pendingRepair[i] = true
    elseif planted.id == "weed" then
      repairCell(i, nil, true)
    end
    print(("Клетка %d: семя израсходовано, посадка не сохранилась. Продолжаю селекцию."):format(i))
    return old
  end
  local changed = not same(planted, child)
  local declined = cropKind(planted.id) == cropKind(child.id) and
    planted.gr <= child.gr and planted.ga <= child.ga and planted.re <= child.re and
    (planted.gr < child.gr or planted.ga < child.ga or planted.re < child.re)
  if consumed ~= 1 or (changed and not declined) then
    local actual = planted.id == "" and "пусто" or
      ("%s %d/%d/%d"):format(planted.id, planted.gr, planted.ga, planted.re)
    goHome()
    error(("Клетка %d, слот %d: ожидался %s %d/%d/%d, датчик видит %s, израсходовано пакетов: %d.")
      :format(i, packet.slot, child.id, child.gr, child.ga, child.re, actual, consumed))
  end
  packet.count = packet.count - consumed
  if declined then
    print(("Клетка %d: гены снизились с %d/%d/%d до %d/%d/%d. Использую фактические гены.")
      :format(i, child.gr, child.ga, child.re, planted.gr, planted.ga, planted.re))
  else
    print(("Родитель %d: %s GR=%d GA=%d RE=%d"):format(i, planted.id, planted.gr, planted.ga, planted.re))
  end
  return old, planted, declined
end

local function storeUnverifiedBatch(candidates, child, store)
  local remaining = {}
  for _, packet in ipairs(candidates) do
    if packet.child ~= child then
      remaining[#remaining + 1] = packet
    elseif packet.count > 0 then
      store[#store + 1] = packet
    end
  end
  return remaining
end

local function settleCandidates(candidates)
  if #candidates == 0 then return candidates end
  local beds = scan()
  if not completeSnapshot(beds) then return candidates end
  local store = {}
  local tried = {}
  local rescan = false
  local replan
  repeat
    replan = false
    for _, move in ipairs(planReplacements(beds, candidates, false, tried)) do
      local cell = move.edge.cell
      tried[cell] = true
      local old, planted, declined = replaceParent(cell, move.edge.parent, move.packet)
      if planted then beds[cell] = planted else rescan = true end
      for _, packet in ipairs(old or {}) do store[#store + 1] = packet end
      if pendingRepair[cell] and not completeSnapshot(scan()) then
        if #store > 0 then stash(store) end
        return candidates
      end
      if declined then
        -- Остальные пакеты с того же растения больше нельзя оценивать по исходным генам.
        candidates = storeUnverifiedBatch(candidates, move.packet.child, store)
        replan = true
        break
      end
    end
  until not replan

  local needed = {}
  if rescan then beds = scan() end
  for _, move in ipairs(planReplacements(beds, candidates, true)) do
    local packet = move.packet
    needed[packet] = (needed[packet] or 0) + 1
  end
  local remaining = {}
  for _, packet in ipairs(candidates) do
    local keep = needed[packet] or 0
    if packet.count > keep then
      store[#store + 1] = {slot = packet.slot, count = packet.count - keep}
    end
    if keep > 0 then
      packet.count = keep
      remaining[#remaining + 1] = packet
    end
  end
  if #store > 0 then stash(store) end
  return remaining
end

local function makeHarvestSpace(candidates)
  unloadJunk()
  -- У одного потомка могут выпасть два отдельных пакета.
  if #freeSlots(HARVEST_SLOTS) >= HARVEST_SLOTS then return candidates, true end
  candidates = settleCandidates(candidates)
  if #freeSlots(HARVEST_SLOTS) >= HARVEST_SLOTS then return candidates, true end
  if #candidates > 0 then return candidates, false end
  goHome()
  error("Для сбора нужны два свободных слота. Освободи место в инвентаре робота.")
end

print("Селекция 3×3: цель — два семени резинового тростника 31/31/0 с разных клеток")
local candidates = {}
local waitingForParents = false
while true do
  local beds = scan()
  local ready = checkBreeding(beds)
  if not ready and not waitingForParents then
    print("Для скрещивания пока нет соседней пары родителей. Продолжаю прополку и восстановление клеток.")
  end
  waitingForParents = not ready
  local snapshot = beds
  for i = 1, 9 do
    local p = beds[i]
    if pendingRepair[i] or not p then
      go(i)
      local block = not pendingRepair[i] and below()
      if pendingRepair[i] or block == TALL_GRASS or block == AIR then
        repairCell(i, nil, p and p.id == "weed")
        snapshot = nil
      end
    elseif p.id == "weed" then
      clearWeed(i)
      snapshot = nil
    end
  end
  for _, i in ipairs(CHILDREN) do
    snapshot = snapshot or scan()
    -- Датчик может привязать новый адрес, только когда жёрдочки меняются на одной клетке за раз.
    if not completeSnapshot(snapshot) then break end
    local child = not pendingRepair[i] and snapshot[i]
    local kind = child and cropKind(child.id)
    local stage = kind and maturity[kind]
    if child and child.id == "weed" then
      clearWeed(i)
      snapshot = nil
    elseif child and child.id ~= "" and (not stage or child.size >= stage) then
      local target = kind == STICKREED and child.gr == 31 and child.ga == 31 and child.re == 0
      local space
      candidates, space = makeHarvestSpace(candidates)
      if not space then break end
      local bags, complete = harvestChild(i, child, stage)
      snapshot = nil
      if bags and #bags > 0 then
        if stage and child.re <= 2 and (not complete or not sameSeedBatch(bags)) then
          print(("Клетка %d: сбор семян неполный или пакеты различаются, отправляю их в МЭ."):format(i))
          stash(bags)
        elseif stage and child.re <= 2 then
          local finished = target and storeResultSeed(recordedResults, i, bags[1]) >= 2
          for _, packet in ipairs(bags) do
            if packet.count > 0 then
              packet.child = child
              candidates[#candidates + 1] = packet
            end
          end
          if finished then
            print("Готово: два пакета с резинового тростника 31/31/0 с разных клеток в сундуке за парковкой.")
            if #candidates > 0 then stash(candidates) end
            unloadJunk(true)
            return
          end
        else
          stash(bags)
        end
      end
    end
  end
  candidates = settleCandidates(candidates)
  compactInventory()
  local _, _, chestWasEmpty = takeChestItems(false)
  local unloaded = unloadJunk(true)
  -- После выгрузки робот на парковке. Сундук оттуда проверить нельзя.
  if (unloaded or not chestWasEmpty) and #freeSlots(1) > 0 then stashLooseSeeds() end
  if #candidates == 0 and not findItem(STICKS, STICK_REFILL_AT) then refillSticks() end
  os.sleep(0.35)
end
