-- Started 2008-11-06 by Shmuel Zeigerman
-- luacheck: globals    smz_Compile     smz_GitRestore
-- luacheck: globals    smz_InsertDate  smz_InsertGUID  smz_ShowGitDiff

extman.Command {
  { "Compile CPP-file" , "smz_Compile"    , "*.cpp{savebefore:yes}", "Alt+F9" },
  { "Launch Diff Tool" , "smz_ShowGitDiff", "Ctrl+Shift+F2"},
  { "Git Restore"      , "smz_GitRestore" ,                },
  { "Insert Date"      , "smz_InsertDate" , "Ctrl+Shift+T" },
  { "Insert GUID"      , "smz_InsertGUID" , "Ctrl+F11"     },
  { "Sort Lines"       , "smz_SortLines"  , "Ctrl+M"       }, -- located in a separate file
}
--------------------------------------------------------------------------------

local function sh_quote(s)
  assert(not s:find("\0", 1, true), "invalid shell argument")
  return "'" .. s:gsub("'", "'\\''") .. "'"
end

local function safe_path(p)
  if p:sub(1, 1) == "-" then
    return "./" .. p
  end
  return p
end

local function RunShellCommand(command)
  print(">"..command)
  local fp, msg = io.popen(command)
  if fp then
    local curpos = output.CurrentPos
    for ln in fp:lines() do print(ln) end
    if fp:close() then
      print("SUCCESS")
    else
      output:GotoPos(curpos)
    end
  else
    print(msg)
  end
end
--------------------------------------------------------------------------------

function smz_InsertGUID()
  if extman.GetProp('PLAT_GTK') then
    local fp = io.popen("uuidgen 2>/dev/null")
    if fp then
      local line = fp:read("*l")
      fp:close()
      if line and line ~= "" then
        editor:AddText('"' .. line:upper() .. '"')
      end
    end
  else
    local su = require "sysutils"
    editor:AddText('"' .. su.Uuid(su.Uuid()):upper() .. '"')
  end
end
--------------------------------------------------------------------------------

function smz_InsertDate()
  local patterns = {
      "%Y-%m-%d",
      "%Y-%m-%d, %a",
      "%Y-%m-%d %H:%M",
      "%Y-%m-%d %H:%M:%S",
      "[%Y-%m-%d]",
      "[%Y-%m-%d, %a]",
      "[%Y-%m-%d %H:%M]",
      "[%Y-%m-%d %H:%M:%S]",
    }
  local list, time = {}, os.time()
  for i,pat in ipairs(patterns) do
    local txt = os.date(pat, time)
    list[i], list[txt] = txt, pat
  end
  extman.UserListShow(list, 1,
    function(txt)
      local pane = editor.Focus and editor or output
      pane:AddText( os.date(list[txt]) )
      return true -- no further handlers should be called
    end)
end
--------------------------------------------------------------------------------

local FAR2M_Includes

local function get_far2m_includes()
  if not FAR2M_Includes then
    local list = {
      ".",
      "../_build/far",
      "../utils/include",
      "../WinPort",
      "far2sdk",
      "src",
      "src/base",
      "src/bookmarks",
      "src/cfg",
      "src/console",
      "src/filemask",
      "src/hist",
      "src/locale",
      "src/macro",
      "src/mix",
      "src/panels",
      "src/plug",
      "src/vt",
    }
    for k,v in ipairs(list) do list[k] = "-I"..v; end
    FAR2M_Includes = table.concat(list, " ")
  end
  return FAR2M_Includes
end

local MUSL_Flag

local function get_musl_flag()
  if MUSL_Flag == nil then
    local fp = io.popen("ldd --version 2>&1")
    local ver = fp and fp:read("*all") or ""
    if fp then fp:close() end
    MUSL_Flag = ver:match("musl") and " -D__MUSL__" or ""
  end
  return MUSL_Flag
end

function smz_Compile()
  local dir_start, rel = props.FilePath:match("^(.-/far2m/far)/(src/.+)$")
  if not dir_start then
    print("OUTSIDE THE WORK TREE"); return
  end

  local incl = get_far2m_includes()
  local flags = "-std=c++17 -Wall -fPIC -D_FILE_OFFSET_BITS=64 -DUNICODE" .. get_musl_flag()
  local command = ("cd %s && g++ %s %s -c %s -o /tmp/far2m_tmp.o 2>&1"):format(
    sh_quote(safe_path(dir_start)), incl, flags, sh_quote(rel))
  RunShellCommand(command)
end
--------------------------------------------------------------------------------

function smz_GitRestore()
  local file_path, file_dir, file_name = props.FilePath, props.FileDir, props.FileNameExt
  if not file_path or file_path == "" then return end

  local command = ("git -C %s restore -- %s 2>&1"):format(
    sh_quote(safe_path(file_dir)),
    sh_quote(file_name)
  )
  RunShellCommand(command)
end
--------------------------------------------------------------------------------

function smz_ShowGitDiff()
  local file_path = props.FilePath
  local file_dir = props.FileDir
  local file_name = props.FileNameExt
  if not file_path or file_path == "" then return end

  -- 1. Ask Git directly if we're in a work tree and get the repo-relative prefix
  local probe_cmd = ("git -C %s rev-parse --is-inside-work-tree --show-prefix 2>/dev/null"):format(
    sh_quote(safe_path(file_dir))
  )
  local p = io.popen(probe_cmd, "r")
  local inside, prefix
  if p then
    inside = p:read("*l")
    prefix = p:read("*l") or ""
    p:close()
  end

  if inside ~= "true" then
    print("smz_ShowGitDiff: file is not inside a Git repository.")
    return
  end

  local rel_path = prefix .. file_name

  -- 2. Prepare temp directory and extract HEAD snapshot
  local tmpdir = (os.getenv("TMPDIR") or "/tmp"):gsub("/+$", "") .. "/scite-diffs"
  os.execute("mkdir -p " .. sh_quote(safe_path(tmpdir)) .. " 2>/dev/null")

  local head_path = tmpdir .. "/HEAD__" .. rel_path:gsub("/", "__")
  os.remove(head_path)

  local gitshow = ("git -C %s show %s > %s 2>/dev/null"):format(
    sh_quote(safe_path(file_dir)),
    sh_quote("HEAD:" .. rel_path),
    sh_quote(head_path)
  )

  if not os.execute(gitshow) then
    os.remove(head_path)
    print("smz_ShowGitDiff: file does not exist in HEAD: " .. rel_path)
    return
  end

  -- 3. Lock snapshot read-only and launch Meld fully detached
  os.execute("chmod 444 " .. sh_quote(safe_path(head_path)) .. " 2>/dev/null")
  local meldcmd = ("meld %s %s </dev/null >/dev/null 2>&1 &"):format(
    sh_quote(safe_path(head_path)),
    sh_quote(safe_path(file_path))
  )
  os.execute(meldcmd)
end
--------------------------------------------------------------------------------
