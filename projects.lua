-- Native Rex project picker. Nothing needs to run outside Rex.
local home = os.getenv("HOME")
local base = home.."/Library/Application Support/Rex Projects/"
local function read(path)
  local f = io.open(path, "r")
  if not f then return nil end
  local data = f:read("*a")
  f:close()
  return assert(rex.json.decode(data))
end

local function catalog()
  local config = read(base.."catalog.json") or {}
  local items, seen, hidden = {}, {}, {}
  local function insert(path, title, detail)
    if seen[path] or hidden[path] then return end
    seen[path] = true
    table.insert(items,{id=path,title=title,subtitle=path,detail=detail,icon="folder"})
  end
  for _,path in ipairs(config.hidden or {}) do hidden[path]=true end
  local roots,children = {},{}
  for _,row in ipairs(config.projects or {}) do
    if row.parent then
      children[row.parent]=children[row.parent] or {}
      table.insert(children[row.parent],row)
    else
      table.insert(roots,row)
    end
  end
  for _,path in ipairs(read(base.."additional.json") or {}) do
    table.insert(roots,{path=path,name=path:match("[^/]+$") or path})
  end
  local jobs={}
  for _,root in ipairs(roots) do
    local git = io.open(root.path.."/.git","r")
    if git then
      git:close()
      jobs[root.path]=rex.exec.start({"/usr/bin/git","-C",root.path,"worktree","list","--porcelain","-z"})
    end
  end
  for _,root in ipairs(roots) do
    insert(root.path,root.name,"项目")
    local trees = {}
    local job=jobs[root.path]
    if job then
      local result = job:wait(2)
      if result and result.ok then
        local primary = true
        local tree
        for field in result.stdout:gmatch("[^%z]+") do
          if field:sub(1,9)=="worktree " then
            tree = {path=field:sub(10)}
            if not primary then table.insert(trees,tree) end
            primary=false
          elseif tree and field:sub(1,18)=="branch refs/heads/" then
            tree.name=field:sub(19)
          end
        end
      end
    end
    local aliases={}
    for _,child in ipairs(children[root.path] or {}) do
      aliases[child.path]=child.name
      if not child.discovered then insert(child.path,root.name.." / "..child.name,"Worktree") end
    end
    for _,tree in ipairs(trees) do
      local exists=io.open(tree.path.."/.git","r")
      if exists then
        exists:close()
        insert(tree.path,root.name.." / "..(aliases[tree.path] or tree.name or tree.path:match("[^/]+$")),"Worktree")
      end
    end
  end
  local counts={}
  for _,item in ipairs(items) do counts[item.title]=(counts[item.title] or 0)+1 end
  for _,item in ipairs(items) do
    if counts[item.title]>1 then
      item.title=item.title.."  ("..(item.id:match("[^/]+$") or item.id)..")"
    end
  end
  return items
end

local function add_project()
  local path=rex.ui.input{title="添加项目目录",placeholder="粘贴文件夹路径，支持 ~/",confirm="添加"}
  if not path then return end
  path=path:gsub("^~/",function() return home.."/" end):gsub("/+$","")
  assert(path:sub(1,1)=="/" and assert(rex.exec({"/bin/test","-d",path})).ok,"请选择存在的绝对目录")
  local file=base.."additional.json"
  local paths=read(file) or {}
  for _,v in ipairs(paths) do if v==path then return end end
  table.insert(paths,path)
  assert(rex.exec({"/bin/mkdir","-p",base}).ok)
  local f=assert(io.open(file..".tmp","w"))
  assert(f:write(rex.json.encode(paths)))
  assert(f:close())
  assert(os.rename(file..".tmp",file))
  return {id=path,title=path:match("[^/]+$")}
end

local function open_project(item, mode)
  local path = item.id
  local digest = assert(rex.exec({"/usr/bin/shasum","-a","256"}, {stdin=path})).stdout
  assert(digest:match("^%x%x%x%x%x%x%x%x%x%x"), "无法计算项目标识")
  local suffix = " · "..digest:sub(1,10)
  local sid, wid
  for _,s in ipairs(assert(rex.call("session.list")).sessions or {}) do
    if (s.label or ""):sub(-#suffix) == suffix then
      assert(not sid, "同一个目录有多个会话")
      sid = s.session_id
    end
  end
  if not sid or mode ~= "open" then
    local options = {cwd=path}
    local label = "Terminal"
    if mode == "claude" or mode == "codex" then
      local tool = home.."/Applications/Rex Projects.app/Contents/Resources/Route/"..mode.."-auto"
      local packaged=io.open(tool,"r")
      if packaged then packaged:close() else tool=home.."/.local/bin/"..mode.."-auto" end
      options.command = {tool}
      label = mode == "claude" and "Claude" or "Codex"
    end
    local layout = rex.layout.block{flavor="com.superlogical.terminal.shell",options=options}
    if sid then
      assert(rex.call("session.attach",{session_id=sid}))
      local w = assert(rex.call("session.new_window",{session_id=sid,window_label=label,layout=layout}))
      wid = w.window_id
    else
      local stop = math.min(#item.title, 110)
      while stop > 0 and (item.title:byte(stop+1) or 0) >= 128 and (item.title:byte(stop+1) or 0) < 192 do
        stop = stop - 1
      end
      local title = item.title:sub(1,stop)
      local s = assert(rex.call("session.create",{label=title..suffix,
        initial_windows={{window_label=label,layout=layout}}}))
      sid = s.session_id
    end
  end
  return {session_id=sid,window_id=wid}
end

local function choose(create)
  local items=catalog()
  table.insert(items,{id="add",title="添加项目文件夹…",icon="folder"})
  local path=rex.ui.pick{title=create and "在项目中新建标签" or "打开或切换项目",items=items,placeholder="搜索项目、分支或路径"}
  if not path then return end
  local item
  if path=="add" then item=add_project()
  else
    for _,v in ipairs(items) do if v.id==path then item=v; break end end
  end
  if not item then return end
  local mode="open"
  if create then
    mode=rex.ui.pick{title=item.title,items={
      {id="claude",title="Claude Code",subtitle="claude-auto"},
      {id="codex",title="Codex",subtitle="codex-auto"},
      {id="terminal",title="终端"}}}
    if not mode then return end
  end
  rex.client.queue("session.select",open_project(item,mode))
end

rex.action{name="project_switch",title="项目 · 打开或切换",run=function() choose(false) end}
rex.action{name="project_launch",title="项目 · 新建 AI 或终端标签",run=function() choose(true) end}
rex.bind("alt+cmd+p","project_switch")
rex.bind("alt+shift+cmd+p","project_launch")
