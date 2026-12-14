--- Animasi "beams" + idle "colorshift" untuk header dashboard Neovim.
---
--- Efek dihitung sekali oleh tarang (Go) lalu di-bake ke lua/beams/data.lua.
--- Animasi ditulis LANGSUNG ke buffer dashboard (tanpa floating window), jadi
--- background-nya otomatis transparan mengikuti Normal/terminal.
---
--- Setelah fase beams selesai, animasi berlanjut ke fase idle (loop) kecuali
--- `vim.g.beams_idle = false`.
---
--- Perintah: :BeamsReplay, :BeamsStop
local M = {}

local uv = vim.uv or vim.loop

--- Log opsional ke file (aktifkan dengan BEAMS_LOG=/tmp/beams.log).
local function log(fmt, ...)
  local path = vim.env.BEAMS_LOG
  if not path then
    return
  end
  local f = io.open(path, "a")
  if f then
    f:write(string.format("[%.0f] ", uv.hrtime() / 1e6) .. string.format(fmt, ...) .. "\n")
    f:close()
  end
end

local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local b64 = {}
for i = 1, #B64 do
  b64[B64:sub(i, i)] = i - 1
end

--- Dekode base64 tanpa dependensi (data hasil bake).
local function decode(s)
  local out = {}
  local acc, bits, n = 0, 0, 0
  for i = 1, #s do
    local ch = s:sub(i, i)
    if ch == "=" then
      break
    end
    local v = b64[ch]
    if v then
      acc = acc * 64 + v
      bits = bits + 6
      while bits >= 8 do
        bits = bits - 8
        n = n + 1
        out[n] = string.char(math.floor(acc / 2 ^ bits) % 256)
      end
      acc = acc % (2 ^ bits)
    end
  end
  return table.concat(out)
end

local decoded ---@type table|nil

local function load_data()
  if decoded then
    return decoded
  end
  local ok, data = pcall(require, "beams.data")
  if not ok or type(data) ~= "table" or type(data.data) ~= "string" then
    return nil
  end

  local bytes = decode(data.data)
  local cells = {}
  local i, len = 1, #bytes
  while i + 3 <= len do
    local x, y, n_lo, n_hi = bytes:byte(i, i + 3)
    local count = n_lo + n_hi * 256
    i = i + 4
    local kf = {}
    for k = 1, count do
      local f, g, c_lo, c_hi = bytes:byte(i, i + 3)
      kf[k] = { f, g, c_lo + c_hi * 256 }
      i = i + 4
    end
    cells[y * data.cols + x + 1] = kf
  end

  decoded = {
    cells = cells,
    cols = data.cols,
    rows = data.rows,
    frames = data.frames,
    fps = data.fps,
    idle_fps = data.idle_fps or data.fps,
    loop_from = data.loop_from or data.frames,
    glyphs = data.glyphs,
    colors = data.colors,
  }
  return decoded
end

M._decode = load_data -- untuk pengujian headless

local hl_cache = {}

local function hl_name(color_index, colors)
  local name = hl_cache[color_index]
  if name then
    return name
  end
  name = "BeamsFG" .. color_index
  vim.api.nvim_set_hl(0, name, { fg = colors[color_index] })
  hl_cache[color_index] = name
  return name
end

--- Cari blok header (6 baris) di buffer dashboard.
--- @return integer|nil row 0-based, integer col (kolom tampilan)
local function find_header(lines)
  for i, line in ipairs(lines) do
    if line:find("██", 1, true) then
      local block = {}
      local ok = true
      for j = 0, 5 do
        local l = lines[i + j]
        if not l then
          ok = false
          break
        end
        block[j + 1] = l
        -- lima baris pertama berisi blok penuh; baris keenam berisi garis bawah
        if j < 5 and not l:find("█", 1, true) then
          ok = false
          break
        end
      end
      if ok and block[6]:find("╚═╝", 1, true) then
        local minpad = math.huge
        for _, l in ipairs(block) do
          local pad = l:match("^(%s*)") or ""
          minpad = math.min(minpad, vim.fn.strdisplaywidth(pad))
        end
        return i - 1, minpad
      end
    end
  end
  return nil
end

local active ---@type table|nil

--- Hentikan animasi. `restore` mengembalikan 6 baris header asli.
local function stop(restore)
  if not active then
    return
  end
  local a = active
  active = nil
  log("stop (restore=%s)", tostring(restore ~= false))
  if a.timer then
    if not a.timer:is_closing() then
      a.timer:stop()
      a.timer:close()
    end
  end
  if not (a.buf and vim.api.nvim_buf_is_valid(a.buf)) then
    return
  end
  pcall(vim.api.nvim_buf_clear_namespace, a.buf, a.ns, 0, -1)
  if restore == false or not a.saved then
    return
  end
  -- Hanya kembalikan header kalau isinya masih frame terakhir milik kita;
  -- kalau snacks sudah me-render ulang (mis. setelah resize), jangan ditimpa.
  local owned = true
  if a.last_line then
    local ok, cur = pcall(vim.api.nvim_buf_get_lines, a.buf, a.row, a.row + 1, false)
    owned = ok and cur[1] == a.last_line
  end
  if not owned then
    log("restore dilewati: buffer sudah di-render ulang")
    return
  end
  pcall(function()
    vim.bo[a.buf].modifiable = true
    vim.api.nvim_buf_set_lines(a.buf, a.row, a.row + #a.saved, false, a.saved)
  end)
  pcall(function()
    vim.bo[a.buf].modifiable = a.modifiable
    vim.bo[a.buf].modified = a.modified
  end)
end

M.stop = function()
  stop(true)
end

--- Render satu frame ke buffer dashboard.
--- `cursors`, `glyph_at`, dan `color_at` harus persisten antar frame: tiap
--- panggilan hanya menerapkan keyframe baru, bukan menggambar ulang semuanya.
---@return integer run_count, string first_line
local function render(data, frame, cursors, glyph_at, color_at, buf, ns, row, pad)
  for i = 1, data.cols * data.rows do
    local kf = data.cells[i]
    if kf then
      local c = cursors[i]
      while c + 1 <= #kf and kf[c + 1][1] <= frame do
        c = c + 1
        glyph_at[i] = kf[c][2]
        color_at[i] = kf[c][3]
      end
      cursors[i] = c
    end
  end

  local out, runs = {}, {}
  for y = 0, data.rows - 1 do
    local parts = { pad }
    local row_runs = {}
    local col_bytes = #pad
    local run_start, run_color
    for x = 0, data.cols - 1 do
      local idx = y * data.cols + x + 1
      local g = glyph_at[idx] or 0
      local c = color_at[idx] or 0
      local glyph = data.glyphs[g + 1] or " "
      parts[#parts + 1] = glyph
      if c ~= 0 then
        if run_color ~= c then
          if run_start then
            row_runs[#row_runs + 1] = { run_start, col_bytes, run_color }
          end
          run_start, run_color = col_bytes, c
        end
      elseif run_start then
        row_runs[#row_runs + 1] = { run_start, col_bytes, run_color }
        run_start, run_color = nil, nil
      end
      col_bytes = col_bytes + #glyph
    end
    if run_start then
      row_runs[#row_runs + 1] = { run_start, col_bytes, run_color }
    end
    out[y + 1] = table.concat(parts)
    runs[y + 1] = row_runs
  end

  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, row, row + data.rows, false, out)
  vim.bo[buf].modifiable = false

  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  local count = 0
  local first_line = out[1]
  for y = 1, data.rows do
    for _, r in ipairs(runs[y]) do
      if r[2] > r[1] then
        vim.api.nvim_buf_set_extmark(buf, ns, row + y - 1, r[1], {
          end_col = r[2],
          hl_group = hl_name(r[3], data.colors),
          priority = 100,
        })
        count = count + 1
      end
    end
  end
  return count, first_line
end

--- Uji cepat tanpa UI: parse data + render beberapa frame ke buffer scratch.
function M.selftest()
  local data = load_data()
  if not data then
    return { ok = false, reason = "data tidak terbaca" }
  end
  local buf = vim.api.nvim_create_buf(false, true)
  local ns = vim.api.nvim_create_namespace("beams-test")
  local cursors, glyphs_t, colors_t = {}, {}, {}
  for i = 1, data.cols * data.rows do
    cursors[i] = 0
    glyphs_t[i] = 0
    colors_t[i] = 0
  end

  local mid = math.max(1, math.floor(data.loop_from / 2))
  local mid_runs = render(data, mid, cursors, glyphs_t, colors_t, buf, ns, 0, "")
  local mid_lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local beam_symbols = 0
  for _, line in ipairs(mid_lines) do
    for _, sym in ipairs({ "▂", "▁", "▌", "▍", "▎", "▏", "_" }) do
      local _, n = line:gsub(sym, "")
      beam_symbols = beam_symbols + n
    end
  end

  for i = 1, data.cols * data.rows do
    cursors[i] = 0
    glyphs_t[i] = 0
    colors_t[i] = 0
  end
  local idle_runs = render(data, data.loop_from + 3, cursors, glyphs_t, colors_t, buf, ns, 0, "")
  local idle_lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)

  vim.api.nvim_buf_delete(buf, { force = true })
  return {
    ok = mid_runs > 0 and beam_symbols > 0 and idle_runs > 0,
    cols = data.cols,
    rows = data.rows,
    frames = data.frames,
    loop_from = data.loop_from,
    fps = data.fps,
    idle_fps = data.idle_fps,
    mid_runs = mid_runs,
    mid_beam_symbols = beam_symbols,
    idle_runs = idle_runs,
    idle_line1 = idle_lines[1],
  }
end

--- Putar animasi pada dashboard yang sedang terbuka.
function M.play()
  if active then
    return
  end
  if vim.g.beams_dashboard == false then
    log("skip: dimatikan lewat g:beams_dashboard")
    return
  end

  local data = load_data()
  if not data then
    log("skip: data tidak terbaca")
    return
  end
  if vim.o.columns < data.cols + 6 or vim.o.lines < data.rows + 4 then
    log("skip: layar terlalu kecil (%dx%d)", vim.o.columns, vim.o.lines)
    return
  end

  local dash_win = vim.api.nvim_get_current_win()
  local dash_buf = vim.api.nvim_get_current_buf()
  if vim.bo[dash_buf].filetype ~= "snacks_dashboard" then
    log("skip: filetype=%s", vim.bo[dash_buf].filetype)
    return
  end

  local lines = vim.api.nvim_buf_get_lines(dash_buf, 0, -1, false)
  local row, pad_cols = find_header(lines)
  if not row then
    log("skip: header tidak ditemukan (%d baris)", #lines)
    return
  end
  local pad = string.rep(" ", pad_cols)

  local saved = {}
  for i = 1, data.rows do
    saved[i] = lines[row + i]
  end

  local ns = vim.api.nvim_create_namespace("beams")
  local cursors, glyph_at, color_at = {}, {}, {}
  for i = 1, data.cols * data.rows do
    cursors[i] = 0
    glyph_at[i] = 0
    color_at[i] = 0
  end

  local intro_interval = math.max(1, math.floor(1000 / math.max(data.fps, 1)))
  local idle_interval = math.max(1, math.floor(1000 / math.max(data.idle_fps, 1)))
  local idle = vim.g.beams_idle ~= false

  local intro_dur = data.loop_from / math.max(data.fps, 1) * 1000
  local idle_frames = math.max(1, data.frames - data.loop_from)

  -- Frame ditentukan dari waktu berjalan, bukan hitungan tick, supaya stall
  -- membuat animasi melompat (skip) alih-alih melambat dan menumpuk drift.
  --- Waktu absolut (ms sejak start) untuk frame berikutnya setelah `elapsed`.
  local function next_time(elapsed)
    if elapsed < intro_dur then
      local n = math.floor(elapsed * data.fps / 1000) + 1
      return n / data.fps * 1000
    end
    local n = math.floor((elapsed - intro_dur) * data.idle_fps / 1000) + 1
    return intro_dur + n / data.idle_fps * 1000
  end

  local function target_frame(elapsed)
    if elapsed < intro_dur then
      return math.min(data.loop_from - 1, math.floor(elapsed * data.fps / 1000))
    end
    if not idle then
      return nil
    end
    local idx = math.floor((elapsed - intro_dur) * data.idle_fps / 1000) % idle_frames
    return data.loop_from + idx
  end

  local state = {
    buf = dash_buf,
    row = row,
    ns = ns,
    saved = saved,
    modifiable = vim.bo[dash_buf].modifiable,
    modified = vim.bo[dash_buf].modified,
    timer = uv.new_timer(),
    frame = -1,
  }
  for i = 1, #data.colors do
    hl_name(i, data.colors)
  end

  active = state

  local tick
  local function schedule(delay)
    if active ~= state or state.paused then
      return
    end
    state.timer:stop()
    state.timer:start(delay, 0, vim.schedule_wrap(tick))
  end

  --- Hitung ulang posisi header setelah dashboard berubah ukuran / di-render
  --- ulang oleh snacks. Mengembalikan false kalau header tidak muat.
  local function geometry()
    if not vim.api.nvim_buf_is_valid(dash_buf) then
      return false
    end
    local win = vim.fn.bufwinid(dash_buf)
    if win == -1 or not vim.api.nvim_win_is_valid(win) then
      return false
    end
    local width = vim.api.nvim_win_get_width(win)
    local height = vim.api.nvim_win_get_height(win)
    local lines = vim.api.nvim_buf_get_lines(dash_buf, 0, -1, false)

    -- Kalau baris header di buffer masih frame terakhir milik kita, snacks
    -- tidak me-render ulang: pad dihitung sendiri dari lebar window
    -- (dashboard memusatkan header: pad = (width - cols) / 2).
    local owned = state.last_line ~= nil and lines[row + 1] == state.last_line
    local newrow, newpad
    if owned then
      newpad = math.max(0, math.floor((width - data.cols) / 2))
      newrow = row
      if newrow + data.rows > height then
        newrow = math.max(0, height - data.rows)
      end
    else
      newrow, newpad = find_header(lines)
      if not newrow then
        return false
      end
    end

    if newpad + data.cols + 1 > width or newrow + data.rows > height then
      log("geometri tidak muat: pad=%d cols=%d width=%d row=%d rows=%d height=%d", newpad, data.cols, width, newrow, data.rows, height)
      return false
    end

    -- Geser baris asli (untuk restore) sebesar perubahan pad.
    local delta = newpad - pad_cols
    local function shift(line)
      if delta == 0 then
        return line
      end
      local lead = line:match("^%s*") or ""
      local n = math.max(0, #lead + delta)
      return string.rep(" ", n) .. line:sub(#lead + 1)
    end

    dash_win, row, pad_cols = win, newrow, newpad
    pad = string.rep(" ", newpad)
    local fresh = {}
    for i = 1, data.rows do
      fresh[i] = owned and shift(saved[i]) or lines[newrow + i]
    end
    saved = fresh
    state.saved = fresh
    state.modifiable = vim.bo[dash_buf].modifiable
    state.modified = vim.bo[dash_buf].modified
    state.width = width
    state.height = height
    log("geometri: row=%d pad=%d width=%d%s", newrow, newpad, width, owned and " (hitung sendiri)" or "")
    return true
  end

  --- Render ulang frame saat ini dengan geometri terbaru.
  local function redraw()
    local _, first = render(data, state.frame, cursors, glyph_at, color_at, dash_buf, ns, row, pad)
    state.last_line = first
  end

  state.pause = function()
    if active ~= state then
      return
    end
    state.paused = true
    state.paused_at = uv.hrtime() / 1e6
    state.timer:stop()
  end

  state.resume = function()
    if active ~= state or not state.paused then
      return
    end
    if not geometry() then
      stop(true)
      return
    end
    state.paused = false
    if state.paused_at then
      state.started_at = state.started_at + (uv.hrtime() / 1e6 - state.paused_at)
      state.paused_at = nil
    end
    redraw()
    local elapsed = uv.hrtime() / 1e6 - state.started_at
    local delay = math.ceil(next_time(elapsed) - elapsed)
    schedule(delay < 1 and 1 or delay)
  end

  state.refresh = function()
    if active ~= state then
      return
    end
    if not geometry() then
      stop(true)
      return
    end
    if not state.paused then
      redraw()
    end
  end

  tick = function()
    if active ~= state then
      return
    end
    -- Tetap animasi selama window dashboard masih menampilkan buffer ini.
    -- Picker/float/notifikasi yang muncul di atasnya tidak menghentikan animasi.
    if
      not vim.api.nvim_buf_is_valid(dash_buf)
      or not vim.api.nvim_win_is_valid(dash_win)
      or vim.api.nvim_win_get_buf(dash_win) ~= dash_buf
    then
      stop(true)
      return
    end

    -- Buka/tutup sidebar mengubah lebar window tanpa event WinResized.
    local win_width = vim.api.nvim_win_get_width(dash_win)
    if state.width and win_width ~= state.width then
      if not geometry() then
        stop(true)
        return
      end
    end

    local now = uv.hrtime() / 1e6
    local elapsed = now - state.started_at
    local f = target_frame(elapsed)
    if not f then
      stop(true)
      return
    end

    if f ~= state.frame then
      if f < state.frame then
        -- Loop: state render persisten harus di-rewind.
        for i = 1, data.cols * data.rows do
          cursors[i] = 0
          glyph_at[i] = 0
          color_at[i] = 0
        end
        log("loop idle dari frame %d", f)
      end
      if f == data.loop_from and not state.idle_logged then
        state.idle_logged = true
        log("masuk fase idle")
      end
      local _, first = render(data, f, cursors, glyph_at, color_at, dash_buf, ns, row, pad)
      state.last_line = first
      state.frame = f
    end

    local delay = math.ceil(next_time(elapsed) - elapsed)
    if delay < 1 then
      delay = 1
    end
    state.timer:stop()
    state.timer:start(delay, 0, vim.schedule_wrap(tick))
  end

  log("mulai: %dx%d intro=%d idle=%s pad=%d row=%d", data.cols, data.rows, data.loop_from, tostring(idle), pad_cols, row)
  -- Render frame 0 seketika: teks statis dari snacks tidak sempat terlihat.
  local _, first = render(data, 0, cursors, glyph_at, color_at, dash_buf, ns, row, pad)
  state.last_line = first
  state.frame = 0
  state.started_at = uv.hrtime() / 1e6
  schedule(intro_interval)
end

--- Pasang autocmd dashboard. Aman dipanggil berkali-kali.
function M.setup()
  local group = vim.api.nvim_create_augroup("beams", { clear = true })
  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = "SnacksDashboardOpened",
    callback = function()
      -- Beri kesempatan snacks menyelesaikan render pertamanya.
      vim.schedule(M.play)
    end,
  })
  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = "SnacksDashboardClosed",
    callback = function()
      stop(true)
    end,
  })
  vim.api.nvim_create_autocmd("BufWipeout", {
    group = group,
    callback = function(ev)
      if active and tonumber(ev.match) == active.buf then
        stop(false)
      end
    end,
  })
  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = "SnacksDashboardUpdatePre",
    callback = function()
      if active and active.pause then
        active.pause()
      end
    end,
  })
  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = "SnacksDashboardUpdatePost",
    callback = function()
      if active and active.resume then
        active.resume()
      end
    end,
  })
  vim.api.nvim_create_autocmd({ "WinResized", "VimResized", "WinNew", "WinClosed" }, {
    group = group,
    callback = function()
      -- Snacks mungkin tidak me-render ulang kalau ukurannya dianggap sama;
      -- refresh sendiri setelah event selesai agar pad/row tetap benar.
      vim.schedule(function()
        if active and active.refresh then
          active.refresh()
        end
      end)
    end,
  })
  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = group,
    callback = function()
      stop(false)
    end,
  })
  vim.api.nvim_create_user_command("BeamsReplay", function()
    M.play()
  end, { desc = "Putar ulang animasi beams di dashboard" })
  vim.api.nvim_create_user_command("BeamsStop", function()
    M.stop()
  end, { desc = "Hentikan animasi beams dan kembalikan header" })
end

return M
