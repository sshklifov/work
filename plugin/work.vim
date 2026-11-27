" vim: set sw=2 ts=2 sts=2 foldmethod=marker:

""""""""""""""""""""""""""""Commit tag"""""""""""""""""""""""""""" {{{
""""""""""""""""""""""""""""""""""""""""""""""""""""""""""""""""""
function! work#ExtractIssue(...)
  let branch = get(a:000, 0, git#GetBranch())
  return matchstr(branch, 'SW-[0-9]\{4\}')
endfunction

function! s:OnNewCommit()
  setlocal spell
  setlocal tw=90
  setlocal cc=91

  const whitelist = map(s:GetTargets(), 'v:val[0]')
  if index(whitelist, FugitiveWorkTree()) < 0
    return
  endif

  let branch = git#GetBranch()
  if branch == 'master' || branch == 'obsidian-master' || branch == 'main'
    return init#Warn('Current branch is %s!', branch)
  endif

  let issue = work#ExtractIssue()
  if empty(getline(1)) && !empty(issue)
    call setline(1, issue .. ': ')
    startinsert!
  endif
endfunction

autocmd FileType gitcommit call s:OnNewCommit()
"}}}

""""""""""""""""""""""""""""Building"""""""""""""""""""""""""""" {{{
""""""""""""""""""""""""""""""""""""""""""""""""""""""""""""""""
" The tree defaults to the one being edited, but can be given, to build a repo other than
" the current buffer's.
function! work#GetMakeCommand(...)
  let dir = get(a:000, 0, FugitiveWorkTree())
  let target = get(a:000, 1, '')
  let repo = fnamemodify(git#SourceRepo(dir), ':t')
  if empty(repo)
    call init#Warn("Not inside a git tracked repo!")
  endif

  if empty(dir)
    let dir = getcwd()
  endif

  let cmds = []
  call add(cmds, printf("cd %s", dir))
  call add(cmds, printf("source %s/environment-setup-armv8a-aisys-linux", g:SDK_DIR))

  let sdk_flags = [
        \ printf("-isystem %s/sysroots/armv8a-aisys-linux/usr/include/c++/%s/", g:SDK_DIR, g:LIBSTD_CPP),
        \ printf("-isystem %s/sysroots/armv8a-aisys-linux/usr/include/c++/%s/aarch64-aisys-linux", g:SDK_DIR, g:LIBSTD_CPP),
        \ ]
  call add(cmds, "export CXXFLAGS=" . string(join(sdk_flags)))

  if repo == 'camera_engine_rkaiq'
    let cmake = printf("cmake -S. -B%s -DCMAKE_BUILD_TYPE=%s", g:BUILD_TYPE, g:BUILD_TYPE)
    let cmake .= printf(" -DIQ_PARSER_V2_EXTRA_CFLAGS='-I%s/sysroots/armv8a-aisys-linux/usr/include/rockchip-uapi;", g:SDK_DIR)
    let cmake .= printf("-I%s/sysroots/armv8a-aisys-linux/usr/include'", g:SDK_DIR)
    let cmake .= " -DCMAKE_EXPORT_COMPILE_COMMANDS=ON -DISP_HW_VERSION='-DISP_HW_V30' -DARCH='aarch64' -DRKAIQ_TARGET_SOC='rk3588'"
  else
    let cmake = printf("cmake -B %s -S . -DCMAKE_EXPORT_COMPILE_COMMANDS=ON -DCMAKE_BUILD_TYPE=%s -DCMAKE_INSTALL_PREFIX=/usr", g:BUILD_TYPE, g:BUILD_TYPE)
  endif

  if repo == 'libalcatraz'
    let cmake .= " -DBUILD_TESTS=0"
    if stridx(g:DEVICE, "rockx") >= 0
      let cmake .= " -DPRELOAD_OPENCV_MAT_SUPPORT=1"
    endif
  endif
  if repo == 'alcatraz-ml-library' || repo == 'badge-and-face' || repo == 'device-health' || repo == 'libalcatraz'
    if stridx(g:DEVICE, "onyx") >= 0
      let cmake .= " -DDEVICE=onyx -DPLATFORM=obsidian"
    elseif stridx(g:DEVICE, "rockx") >= 0
      let cmake .= " -DDEVICE=obsidian -DPLATFORM=obsidian"
    elseif stridx(g:DEVICE, "bd-pre-evt-devkit") >= 0 || stridx(g:DEVICE, "rock-mini-p10") >= 0
      let cmake .= " -DDEVICE=bd -DPLATFORM=bd"
      " The devkit has no speaker and its SDK has no libalcatraz_audio.
      if stridx(g:DEVICE, "bd-pre-evt-devkit") >= 0
        let cmake .= " -DENABLE_AUDIO=OFF"
      endif
    endif
  endif

  if repo == 'device-health'
    let cmake .= " -DBUILD_TESTS=ON"
  endif
  if repo == 'alcatraz-telemetry'
    let cmake .= " -DTELEMETRY_BACKEND=opentelemetry -DBUILD_TESTS=ON"
  endif

  " Build specific flags
  if g:BUILD_TYPE == 'Release'
    let cmake .= ' -DCMAKE_CXX_FLAGS_RELEASE="-g1 -fno-omit-frame-pointer"'
  elseif g:BUILD_TYPE == 'RelWithDebinfo'
    let cmake .= ' -DCMAKE_CXX_FLAGS_RELWITHDEBINFO="-Og -g2"'
  elseif g:BUILD_TYPE == 'Debug'
    let cmake .= ' -DCMAKE_CXX_FLAGS_DEBUG="-O0 -g -ggdb -U_FORTIFY_SOURCE"'
  endif

  let build = printf("cmake --build %s -j 10", g:BUILD_TYPE)
  if !empty(target)
    let build .= " --target " . target
  endif

  let build_dir = printf("%s/%s", dir, g:BUILD_TYPE)
  if !isdirectory(build_dir)
    call add(cmds, cmake)
  endif
  call add(cmds, build)
  let command = ["/bin/bash", "-c", join(cmds, ';')]
  return command
endfunction

command! -nargs=? -bang -complete=customlist,s:MakeCompl Make
      \ call qutil#Make(work#GetMakeCommand(FugitiveWorkTree(), <q-args>), #{preview: <bang>0})

" Targets of the configured build tree, without object files, install/* and other noise.
function! s:MakeCompl(ArgLead, CmdLine, CursorPos)
  " Makefiles print '... target', Ninja prints 'target: phony'. Anything else (e.g. configure
  " output when the tree isn't configured yet) is dropped.
  let targets = systemlist(work#GetMakeCommand(FugitiveWorkTree(), 'help'))
        \ ->map({_, l -> matchstr(l, '^\.\.\. \zs[^ ]\+\|^[^ :]\+\ze: phony')})
        \ ->filter({_, t -> !empty(t) && t !~ '[/.]' && t !~ '_cache$\|^depend$\|^list_install_components$\|^help$'})
  return targets->filter({_, t -> stridx(t, a:ArgLead) == 0})
endfunction

function! s:ChangeBuildType(new_type)
  " Avoids a lot of user errors
  call system(["ssh", g:HOST, printf("rm -r /%s/%s", g:RSYNC_DIR, g:BUILD_TYPE)])
  let g:BUILD_TYPE = a:new_type
  call s:FlushShada()
endfunction

command! -nargs=0 Debug call s:ChangeBuildType("Debug")

command! -nargs=0 Release call s:ChangeBuildType("Release")

command! -nargs=0 RelWithDeb call s:ChangeBuildType("RelWithDeb")

function! s:ResolveEnvFile()
  let fname = expand("%:f")
  let resolved = ""
  if stridx(fname, "include/RealSenseID") >= 0
    let idx = stridx(fname, "include/RealSenseID")
    let resolved = expand("~/RealSenseID/") . fname[idx:]
  elseif stridx(fname, "include/alcatraz") >= 0
    let idx = stridx(fname, "include/alcatraz")
    let resolved = expand("~/libalcatraz/") . fname[idx:]
  elseif stridx(fname, "include/rockchip") >= 0
    let basename = fnamemodify(fname, ":t")
    let resolved = expand("~/mpp/inc/") . basename
  elseif stridx(fname, "include/liveMedia") >= 0
    let part = matchlist(fname, 'include/liveMedia/\(.*\)')[1]
    let resolved = expand("~/live/liveMedia/include/") . part
  elseif stridx(fname, "include/UsageEnvironment") >= 0
    let part = matchlist(fname, 'include/UsageEnvironment/\(.*\)')[1]
    let resolved = expand("~/live/UsageEnvironment/include/") . part
  elseif stridx(fname, "include/BasicUsageEnvironment") >= 0
    let part = matchlist(fname, 'include/BasicUsageEnvironment/\(.*\)')[1]
    let resolved = expand("~/live/BasicUsageEnvironment/include/") . part
  elseif stridx(fname, "include/groupsock") >= 0
    let part = matchlist(fname, 'include/groupsock/\(.*\)')[1]
    let resolved = expand("~/live/groupsock/include/") . part
  elseif stridx(fname, "hiredis") >= 0
    let basename = fnamemodify(fname, ":t")
    let resolved = expand("~/hiredis/") .. basename
  endif

  if filereadable(resolved)
    let view = winsaveview()
    exe "edit " . resolved
    call winrestview(view)
  else
    let Cb = function('s:OnEnvRepo', [fname])
    call qutil#CreateOneShotQuickfix(qutil#GetRepos(), 'Choose repo', Cb)
    echo "Not found in database, please choose where to search!"
  endif
endfunction

function! s:OnEnvRepo(fname, repo)
  let basename = fnamemodify(a:fname, ':t')
  let files = qsearch#GetFiles(a:repo, "-name", basename)
  let parts = split(a:fname, '/', 1)
  for pos in range(1, 3)
    let str = join(parts[-pos:-1], '/')
    let new_files = filter(copy(files), 'stridx(v:val, str) >= 0')
    if empty(new_files)
      break
    endif
    let files = new_files
  endfor
  call qutil#CreateOneShotQuickfix(files, 'Matches', function('s:DropEnvFile'))
endfunction

function! s:DropEnvFile(file)
  let view = winsaveview()
  exe "edit " . a:file
  call winrestview(view)
endfunction

command! -nargs=0 Clean call system("rm -rf " . FugitiveFind(g:BUILD_TYPE))
command! -nargs=0 -bang Remake exe "Clean" | exe "Make<bang>"
nnoremap <silent> <leader>env :call <SID>ResolveEnvFile()<CR>

function! s:ListPackages(args)
  let paths = []
  call add(paths, g:SDK_DIR .. "/sysroots/armv8a-aisys-linux/usr/lib/pkgconfig")
  call add(paths, g:SDK_DIR .. "/sysroots/armv8a-aisys-linux/usr/share/pkgconfig")
  let cmd = printf("PKG_CONFIG_PATH=%s pkg-config --list-all", join(paths, ":"))
  let output = init#SystemOrThrow(cmd)
  call filter(output, "stridx(tolower(v:val), tolower(a:args)) >= 0")
  call qutil#CreateOneShotQuickfix(output, 'Packages', function('s:OpenPackage', [paths]))
endfunction

function! s:OpenPackage(paths, entry)
  let name = split(a:entry)[0]
  for path in a:paths
    let file = path .. "/" .. name .. ".pc"
    if filereadable(file)
      exe "edit " .. fnameescape(file)
      return
    endif
  endfor
  echo printf("No .pc file for %s!", name)
endfunction

command! -nargs=* Packages call s:ListPackages(<q-args>)
"}}}

""""""""""""""""""""""""""""Host commands"""""""""""""""""""""""""""" {{{
"""""""""""""""""""""""""""""""""""""""""""""""""""""""""""""""""""""
function! JournalCompl(ArgLead, CmdLine, CursorPos)
  if a:CursorPos < len(a:CmdLine)
    return []
  endif
  let services = s:GetServices()
  return filter(services, 'stridx(v:val, a:ArgLead) >= 0')
endfunction

" -u expands into its own disjunctions, which collide with an explicit "+" and
" silently collapse the match set to empty. Expand it by hand: same result as -u
" (incl. PID 1's messages about the unit), but still OR-able.
function! s:UnitMatches(services)
  let own = map(copy(a:services), '"_SYSTEMD_UNIT=" .. v:val')
  let pid1 = map(copy(a:services), '"UNIT=" .. v:val') + ["_PID=1"]
  return empty(a:services) ? [] : own + ["+"] + pid1
endfunction

let s:max_boot_lines = 100000

" Buffer header lines: uptime, plus a warning when -b covers less than the whole
" boot (journald vacuums oldest-first, so "since boot" is not what it looks like).
" The caller appends any local warnings and the separator.
let s:header =
      \ "b=$(awk '/^btime/{print $2}' /proc/stat); n=$(date +%s);" ..
      \ " o=$(journalctl -q -b -o short-unix --no-pager | head -1 | cut -d. -f1);" ..
      \ " o=${o:-$b}; d=$((o-b));" ..
      \ " f() { if [ $1 -ge 86400 ]; then echo \"$(($1/86400))d $((($1%86400)/3600))h\";" ..
      \ " elif [ $1 -ge 3600 ]; then echo \"$(($1/3600))h $((($1%3600)/60))m\";" ..
      \ " else echo \"$(($1/60))m\"; fi; };" ..
      \ " h=$(echo \"Uptime: $(f $((n-b)))\";" ..
      \ " [ $d -gt 60 ] && echo \"Journal rotated: $(f $d) lost," ..
      \ " showing logs from $(date -d @$o +%T)\");" ..
      \ " echo \"$h\""

" Each arg is a substring filter; a service is included if it matches any of them.
" No args means no filter, i.e. every service.
function s:ChooseBootLogs(bang, ...)
  let filters = empty(a:000) ? [""] : a:000
  let enabled = []
  for service in s:GetServices()
    for filter in filters
      if stridx(service, filter) >= 0
        call add(enabled, service)
        break
      endif
    endfor
  endfor
  call s:ShowBootLogs(a:bang, enabled)
endfunction

function s:ShowBootLogs(bang, services)
  let matches = s:UnitMatches(a:services)
  let cmd = ["journalctl", "-b", "--no-pager"] + matches
  if !empty(a:bang)
    " OR in warnings / errors from every other unit on the host
    if !empty(matches)
      " journalctl rejects a "+" that does not sit between terms
      call add(cmd, "+")
    endif
    for prio in range(0, 4)
      call add(cmd, "PRIORITY=" .. prio)
    endfor
  endif
  " Empty means no unit filter, i.e. everything the bang pulled in
  let error_services = empty(a:bang) ? a:services : []
  call init#OnJobMaxOutput(["ssh", g:HOST, join(cmd)], s:max_boot_lines, expand("<SID>") .. 'OnBootLogs', error_services)
endfunction

function! s:OnBootLogs(error_services, output)
  let header = systemlist(["ssh", g:HOST, s:header])
  " One line past the limit means the job was cut short and the tail is missing
  if len(a:output) > s:max_boot_lines
    call add(header, printf("Output truncated at %d lines", s:max_boot_lines))
  endif
  call add(header, repeat("=", max(map(copy(header), 'strwidth(v:val)'))))

  enew
  call setline(1, header + a:output)
  setlocal nomodified nomodifiable
  " Color warnings / errors in a separate job
  let nr = bufnr()
  let b:logs = a:output
  let b:log_offset = len(header)
  let b:cb_count = 2
  let ns = nvim_create_namespace('boot')
  for i in range(len(header))
    if header[i] =~# '^\%(Journal rotated\|Output truncated\)'
      call nvim_buf_set_extmark(nr, ns, i, 0, #{line_hl_group: "ErrorMsg"})
    endif
  endfor
  for [prio, hl] in [["3", "ErrorMsg"], ["4..4", "WarningMsg"]]
    let cmd = ["journalctl", "-q", "-b", "--no-pager", "-p", prio] + s:UnitMatches(a:error_services)
    call init#OnJobOutput(["ssh", g:HOST, join(cmd)], "work#OnBootColoredLog", nr, hl)
  endfor
endfunction

function! work#OnBootColoredLog(bufnr, hl, output)
  let ns = nvim_create_namespace('boot')
  let idx = 0
  let haystack = getbufvar(a:bufnr, "logs")
  let offset = getbufvar(a:bufnr, "log_offset", 0)
  for needle in a:output
    if !empty(needle)
      let pos = index(haystack, needle, idx)
      if pos >= 0
        call nvim_buf_set_extmark(a:bufnr, ns, pos + offset, 0, #{line_hl_group: a:hl})
        let idx = pos + 1
      else
        call setbufvar(a:bufnr, "show_warning", v:true)
      endif
    endif
  endfor

  let count = getbufvar(a:bufnr, "cb_count") - 1
  call setbufvar(a:bufnr, "cb_count", count)
  if count == 0
    if getbufvar(a:bufnr, "show_warning")
      call init#Warn("Partial highlight.")
    endif
    call setbufvar(a:bufnr, "logs", [])
  endif
endfunction

command! -nargs=* -bang -complete=customlist,JournalCompl Boot call s:ChooseBootLogs("<bang>", <f-args>)

function! s:HistoryDir()
  let dir = stdpath('state') .. "/history"
  if !isdirectory(dir)
    call mkdir(dir, "p")
  endif
  return dir
endfunction

function! s:RemoteHistoryFile()
  return printf("%s/%s.bash_history", s:HistoryDir(), g:DEVICE)
endfunction

" Newest first, this device's commands ahead of the other devices'.
function! s:AllHistoryCommands()
  let current = s:RemoteHistoryFile()
  let files = glob(s:HistoryDir() .. "/*.bash_history", 0, 1)
  call filter(files, "v:val !=# current")
  let seen = {}
  let cmds = []
  for file in [current] + files
    if !filereadable(file)
      continue
    endif
    for line in reverse(readfile(file))
      if !empty(line) && !has_key(seen, line)
        let seen[line] = 1
        call add(cmds, line)
      endif
    endfor
  endfor
  return cmds
endfunction

function! s:SyncRemoteHistory()
  if work#IsHostSimulated() || !work#GetHostStatus()
    return
  endif

  let file = s:RemoteHistoryFile()
  let remote_history = init#SystemOrThrow(["ssh", g:HOST, "cat ~/.bash_history 2>/dev/null || true"])
  let local_history = filereadable(file) ? readfile(file) : []

  let seen = {}
  let merged = []
  for line in reverse(local_history + remote_history)
    if !empty(line) && !has_key(seen, line)
      let seen[line] = 1
      call add(merged, line)
    endif
  endfor
  call writefile(reverse(merged), file)
endfunction

function! s:OpenTerminal(arg)
  if empty(a:arg)
    call init#SshTerminal()
    return
  endif

  call s:SyncRemoteHistory()
  let cmds = s:AllHistoryCommands()

  call filter(cmds, "stridx(v:val, a:arg) >= 0")
  let label = 'Remote command'
  call qutil#CreateCustomQuickfix(cmds, label, function("s:ExecuteCommand"))
endfunction

function! s:ExecuteCommand()
  let lnum = line('.')
  let buf = bufnr()
  let job_result = getbufvar(buf, 'job_result', #{})
  if has_key(job_result, lnum)
    let [code, lines] = job_result[lnum]
    if empty(lines) || (len(lines) == 1 && empty(lines[0]))
      echo "Nothing to show."
      return
    endif
    let description = (code == 0) ? 'Output' : 'Error'
    return init#CustomBottomBuffer(description, lines)
  endif
  let cmd = ["ssh", g:HOST, getline(lnum)]
  call init#OnJobResult(cmd, #{stdout: 1, stderr: 1, exit_code: 1}, function('s:OnExecutedCommand', [buf, lnum]))
  let ns = nvim_create_namespace('command_result')
  call nvim_buf_set_extmark(buf, ns, lnum - 1, 0, #{line_hl_group: 'DiagnosticUnnecessary'})
endfunction

function! s:OnExecutedCommand(buf, lnum, result)
  let job_result = getbufvar(a:buf, 'job_result', #{})
  let exit_code = a:result.exit_code
  let ns = nvim_create_namespace('command_result')
  if exit_code == 0
    let job_result[a:lnum] = [exit_code, a:result.stdout]
    call nvim_buf_set_extmark(a:buf, ns, a:lnum - 1, 0, #{line_hl_group: 'DiagnosticOk'})
  else
    let job_result[a:lnum] = [exit_code, a:result.stderr]
    call nvim_buf_set_extmark(a:buf, ns, a:lnum - 1, 0, #{line_hl_group: 'DiagnosticError'})
  endif
  call setbufvar(a:buf, 'job_result', job_result)
endfunction

command! -nargs=* T call s:OpenTerminal(<q-args>)

function! s:RemoteFileCommand(what, cb)
  if empty(a:what)
    let files = init#RemoteRecentFiles(g:HOST)
  else
    call system(["ssh", g:HOST, "[ -f " .. a:what .. " ]"])
    if v:shell_error
      let files = init#RemoteFindFiles(g:HOST, a:what)
    else
      let files = [a:what]
    endif
  endif
  if len(files) <= 0
    echo "Nothing to show."
  else
    call qutil#CreateOneShotQuickfix(files, 'Remote files', a:cb)
  endif
endfunction

" rsync pulls files and directories alike, so a single traversal looks for both.
" Directories get a trailing slash to say what is about to come down.
function! s:RemoteFindPaths(pattern)
  let cmd = 'find / \( -path /proc -o -path /sys -o -path /run \) -prune -o'
        \ .. printf(' -regex ".*%s.*"', a:pattern)
        \ .. ' \( -type d -exec printf "%s/\n" {} + -o -type f -print \)'
  let paths = systemlist(["ssh", g:HOST, cmd])
  " -exec flushes in batches, so the directories come out last unsorted.
  return v:shell_error ? [] : sort(paths)
endfunction

function! s:DownloadCommand(what)
  if empty(a:what)
    let paths = init#RemoteRecentFiles(g:HOST)
  else
    " An argument that already names something skips the filesystem walk.
    let path = shellescape(a:what)
    call system(["ssh", g:HOST, printf("[ -e %s ]", path)])
    if v:shell_error
      let paths = s:RemoteFindPaths(a:what)
    else
      call system(["ssh", g:HOST, printf("[ -d %s ]", path)])
      let paths = [v:shell_error ? a:what : a:what .. "/"]
    endif
  endif
  if empty(paths)
    echo "Nothing to show."
  else
    call qutil#CreateOneShotQuickfix(paths, 'Remote paths', 'work#DownloadRemote')
  endif
endfunction

function! work#SelectRemoteFile(file)
  call init#Sshfs(g:HOST, a:file)
endfunction

function! work#DownloadRemote(path)
  " Strip trailing slashes, otherwise rsync copies just the contents of a
  " directory and fnamemodify() can no longer tell us its name.
  let path = substitute(a:path, '/\+$', '', '')
  let url = printf("%s:%s", g:HOST, path)
  call init#SystemOrThrow(["rsync", "-rlt", url, expand("~/Downloads")])
  let result = expand("~/Downloads/" .. fnamemodify(path, ":t"))
  call init#ToClipboard(result)
  if isdirectory(result)
    exe "e " .. result
  elseif filereadable(result)
    let bytes = readfile(result, 'b', 200)
    for l in bytes
      if l =~# '[^\x09\x0A\x0D\x20-\x7E]'
        echo "Download " .. result
        return
      endif
    endfor
    exe "e " .. result
  endif
endfunction

function! work#Upload(path)
  if !filereadable(expand("%:p"))
    return init#Warn("No file to upload!")
  endif
  let dest = empty(a:path) ? printf("%s/%s", g:RSYNC_DIR, expand("%:t")) : a:path
  call init#Upload(g:HOST, dest)
endfunction

function! UploadCompl(ArgLead, CmdLine, CursorPos)
  if a:CursorPos < len(a:CmdLine)
    return []
  endif
  return init#RemoteFindDirs(g:HOST, a:ArgLead)
endfunction

function! RemoteExeCompl(ArgLead, CmdLine, CursorPos)
  if a:CursorPos < len(a:CmdLine)
    return []
  endif
  let pat = "*" . a:ArgLead . "*"
  let find = printf("find %s/%s -name %s -type f -executable", g:RSYNC_DIR, g:BUILD_TYPE, shellescape(pat))
  let result = systemlist(["ssh", "-o", "ConnectTimeout=1", g:HOST, find])
  return filter(result, 'v:val !~ ".sh$"')
endfunction

function! s:OnRsyncStdout(_0, data, _1)
  for data in a:data
    let text = substitute(data, '\n', '', 'g')
    if len(text) > 0
      let m = matchlist(text, '[0-9]\+%')
      if len(m) > 0 && !empty(m[0])
        let g:statusline_dict['sync'] = 'Syncing ' .. m[0]
      endif
    endif
  endfor
endfunction

function! s:OnRsyncExit(post_cmds, cb, _0, code, _1)
  if a:code == 0
    if !empty(a:post_cmds)
      call init#Jobstart(["ssh" , g:HOST, a:post_cmds])
    endif
    call function(a:cb)()
  else
    echom "Sync failed!"
  endif
  let g:statusline_dict['sync'] = ''
endfunction

function! s:RemoteSyncExes(dir, exes, cb)
  let dir = a:dir
  if !isdirectory(dir) && !filereadable(dir)
    echo "Not found: " . dir
    return
  endif
  " Remove leading / or rsync will be naughty
  if dir[-1:-1] == '/'
    let dir = dir[0:-2]
  endif
  const remote_dir = g:HOST . ":" . g:RSYNC_DIR

  let cmd = ["rsync", "-rlt"]
  " Include all directories
  call add(cmd, '--include=*/')
  " Include all executables
  let post_cmds = []
  for exe in a:exes
    call add(cmd, '--include=' . exe)
    " Post cmd
    let remote_exe = printf("%s/%s/%s", g:RSYNC_DIR, g:BUILD_TYPE, exe)
    if exe =~ 'obsidian-video$' || exe =~ 'rock-video$'
      call add(post_cmds, "setcap cap_sys_nice+ep " .. remote_exe)
    elseif exe =~ 'mock_video$'
      call add(post_cmds, "setcap cap_kill+ep " .. remote_exe)
    elseif exe =~ 'librsid_debug.so$'
      call add(post_cmds, "cp " .. remote_exe .. " /usr/lib")
    endif
  endfor
  " Exclude rest. XXX: ORDER OF FLAGS MATTERS!
  call add(cmd, '--exclude=*')
  call extend(cmd, ["--info=progress2", "--out-format='%n'", dir, remote_dir])

  let OnExit = funcref("s:OnRsyncExit", [join(post_cmds, ';'), a:cb])
  call init#Jobstart(cmd, #{on_stdout: funcref("s:OnRsyncStdout"), on_exit: OnExit})
endfunction

function! s:GetSyncTargets(...)
  let pat = get(a:000, 0, '.*')
  let dir = FugitiveFind(g:BUILD_TYPE)
  let exes = systemlist(["find", dir, "-type", "f", "-executable", "-regex", pat, "-printf", "%P\n"])
  return exes
endfunction

function! s:RemoteSyncAll(dir)
  function! s:ShowSyncMessage()
    echo "Synced!"
  endfunction
  let exes = s:GetSyncTargets()
  call s:RemoteSyncExes(a:dir, exes, "s:ShowSyncMessage")
endfunction

function work#SyncOne(bang, dir, exe)
  if exists('s:services_status')
    let systemd_name = get(s:GetServiceUnits(a:exe), 0, '')
    let status = get(s:services_status, systemd_name, "inactive")
    if a:bang != "!" && status != "inactive" && status != "failed"
      return init#Warn("Service %s is %s!", systemd_name, status)
    endif
  endif
  " Build clipboard string.
  let remote_exe = printf("%s/%s/%s", g:RSYNC_DIR, g:BUILD_TYPE, a:exe)
  " Check if there is a configured user.
  let [user, flags] = s:GetUserAndFlags(remote_exe)
  let cmd = remote_exe
  if !empty(user)
    let cmd = printf("sudo -u %s %s", user, cmd)
  endif
  if !empty(flags)
    let cmd = printf("%s %s", cmd, flags)
  endif
  " libfoo.so is built by target foo
  let target = substitute(fnamemodify(a:exe, ':t'), '^lib\(.*\)\.so$', '\1', '')
  let Sync = { -> s:RemoteSyncExes(a:dir, [a:exe], function("init#ToClipboard", [cmd]))}
  call qutil#Make(work#GetMakeCommand(fnamemodify(a:dir, ':p:h:h'), target), #{on_success: Sync})
endfunction

command! -bang -nargs=? -complete=customlist,SyncCompl Sync
      \ call s:GetSyncTargets()->qutil#CommandPass(<q-args>)->qutil#CreateOneShotQuickfix('Sync', 'work#SyncOne', "<bang>", FugitiveFind(g:BUILD_TYPE))

function! SyncCompl(ArgLead, CmdLine, CursorPos)
  if a:CursorPos < len(a:CmdLine)
    return []
  endif
  return s:GetSyncTargets()->qutil#FileCompletionPass(a:ArgLead)
endfunction

function! s:Resync()
  let dir = FugitiveFind(g:BUILD_TYPE)
  call qutil#Make(work#GetMakeCommand(), #{on_success: { -> s:RemoteSyncAll(dir)}})
endfunction

function! work#Debug(arg, opts)
  let opts = a:opts
  const exe = split(a:arg, ' ')[0]
  let opts['exe'] = a:arg
  let opts['ssh'] = g:HOST

  " Check if there is a configured user/flags.
  let [user, flags] = s:GetUserAndFlags(exe)
  if !empty(user)
    let opts['user'] = user
  endif
  " Don't override flags set by a:arg
  if a:arg == exe && !empty(flags)
    let opts['exe'] = printf('%s %s', exe, flags)
  endif

  " Add a command to be executed once there is an inferior.
  if !has_key(opts, 'post_cmds')
    let opts['post_cmds'] = []
  endif
  let aisys_sdk_subst = printf('set substitute-path /usr/src/debug %s/sysroots/armv8a-aisys-linux/usr/src/debug', g:SDK_DIR)
  call add(opts['post_cmds'], aisys_sdk_subst)

  " Call main debugging routine.
  call init#Debug(opts)
endfunction

function! s:GetApps()
  let apps = #{
        \ rtsp-server: #{user: "rtsp-server", services: ["rtsp-server.service", "rtsp-server-noauth.service", "rtsp-server.socket"]},
        \ badge_and_face: #{user: "badge_and_face", services: ["badge-and-face.service"]},
        \ qrcode-scanner: #{user: "rock-bootstrap", services: ["qrcode-scanner.service"]},
        \ device-health: #{user: "device-health", services: ["device-health.service"]}
        \ }
  if stridx(g:DEVICE, "bd-pre-evt-devkit") >= 0 || stridx(g:DEVICE, "rock-mini-p10") >= 0
    let apps["bd-video"] = #{user: "rock-video", services: ["bd-video.service"]}
    return apps
  endif

  if stridx(g:DEVICE, "rockx") >= 0
    let apps["obsidian-video"] = #{user: "rock-video", services: ["obsidian-video.service"]}
  elseif stridx(g:DEVICE, "onyx") >= 0
    let apps["rock-video"] = #{user: "rock-video", services: ["rock-video.service"]}
  endif
  return apps
endfunction

function! s:GetUserAndFlags(exe)
  let key = fnamemodify(a:exe, ':t')
  let apps = s:GetApps()
  if has_key(apps, key)
    let user = get(apps[key], 'user', '')
    return [user, '']
  endif
  if key == 'mock_video'
    return ['rock-video', '/tmp/capture']
  elseif key == 'capture-video'
    return ['rock-video', '-n=100']
  endif
  return ['', '']
endfunction

" Every unit running the executable, main service first. Empty if unsupported.
function! s:GetServiceUnits(exe)
  let key = fnamemodify(a:exe, ':t')
  return init#Get(s:GetApps(), key, 'services', [])
endfunction

" Executables from the local build directory which map to a systemd unit.
function! s:GetSystemdTargets()
  return filter(s:GetSyncTargets(), '!empty(s:GetServiceUnits(v:val))')
endfunction

command! -nargs=? -complete=customlist,SystemdCompl Systemd
      \ call s:GetSystemdTargets()->qutil#CommandPass(<q-args>)->qutil#CreateOneShotQuickfix('Systemd', function('s:RunAsService'))
command! -nargs=? -complete=customlist,SystemdCompl Journal
      \ call s:GetSystemdTargets()->qutil#CommandPass(<q-args>)->qutil#CreateOneShotQuickfix('Systemd', function('s:RunAsService'))
cabbr Sysd Systemd

function! SystemdCompl(ArgLead, CmdLine, CursorPos)
  if a:CursorPos < len(a:CmdLine)
    return []
  endif
  return s:GetSystemdTargets()->qutil#FileCompletionPass(a:ArgLead)
endfunction

" Rebuild, sync and then install the executable over the one the units run.
function! s:RunAsService(exe)
  let units = s:GetServiceUnits(a:exe)
  if empty(units)
    return init#Warn("Unsupported: %s", fnamemodify(a:exe, ":t"))
  endif
  let dir = FugitiveFind(g:BUILD_TYPE)
  let Restart = function('s:RestartService', [a:exe, units])
  call qutil#Make(work#GetMakeCommand(), #{on_success: { -> s:RemoteSyncExes(dir, [a:exe], Restart)}})
endfunction

function! s:RestartService(exe, units)
  let remote_path = printf("%s/%s/%s", g:RSYNC_DIR, g:BUILD_TYPE, a:exe)
  let all = join(a:units)
  let cmds = []
  " Only some of the units are meant to run at a time, so remember which ones
  " were up and bring back exactly those. Fall back to the main service.
  call add(cmds, printf('active=""; for u in %s; do if systemctl is-active -q $u; then active="$active $u"; fi; done', all))
  call add(cmds, printf('active=${active:-%s}', a:units[0]))
  call add(cmds, printf('echo Stopping %s...', all))
  call add(cmds, printf("systemctl stop %s", all))
  call add(cmds, printf("rsync -a --xattrs %s /usr/bin/", remote_path))
  call add(cmds, 'echo Starting$active...')
  call add(cmds, "systemctl start $active")
  call add(cmds, "journalctl -f -u " .. join(a:units, " -u "))

  call init#SmartSplit()
  call init#Termopen(["ssh", g:HOST, join(cmds, ' && ')])
endfunction

function! s:DetermineConfig(host, Cb)
  call init#OnJobOutput(["ssh", '-G', a:host], expand("<SID>") .. 'OnConfig', a:host, a:Cb)
endfunction

function! s:OnConfig(host, Cb, output)
  let control = filter(copy(a:output), 'v:val =~ "^controlpath"')
  if empty(control)
    call init#Warn("Control file does not exist for " .. a:host)
    let g:HOST_CONTROL = ""
  else
    let g:HOST_CONTROL = expand(split(control[0])[1])
  endif

  let ip = filter(copy(a:output), 'v:val =~ "^hostname"')
  if empty(ip)
    call init#Warn("Failed to determine IP for " .. a:host)
    let g:HOST_IP = ""
  else
    let g:HOST_IP = expand(split(ip[0])[1])
  endif

  let g:HOST = a:host
  call a:Cb()
endfunction

function! work#ControlFileExists()
  return has_key(g:, "HOST_CONTROL") && !empty(g:HOST_CONTROL) && filereadable(g:HOST_CONTROL)
endfunction

function! work#GetHostStatus()
  return get(s:, 'control_file_exists', v:false)
endfunction

function! work#IsHostSimulated()
  const is_invalid = stridx(g:HOST, ".invalid") >= 0
  return is_invalid
endfunction

" A simulated host never gets written
function! s:FlushShada()
  if !work#IsHostSimulated()
    call init#FlushShada()
  endif
endfunction

function! s:MonitorControlFile()
  " Watch wherever ControlPath points; it is not under ~/.ssh in the devnvim container.
  let dir = fnamemodify(g:HOST_CONTROL, ':h')
  call init#Jobstart(["inotifywait", "-mq", "-e", "create,delete", dir], #{on_stdout: expand("<SID>") .. 'OnControlFileEvent'})
  call s:OnControlFileEvent()
endfunction

function! s:OnControlFileEvent(...)
  let s:control_file_exists = work#ControlFileExists()
  if !s:control_file_exists
    echom "SSH master died..."
  endif
  redrawstatus
endfunction

function! s:EnsureMaster()
  if work#ControlFileExists()
    call init#OnJobExit(["ssh", "-O", "check", "-S", g:HOST_CONTROL, g:HOST], function("s:OnMasterCheck"))
  else
    call s:StartMaster()
  endif
endfunction

function! s:OnMasterCheck(code)
  if a:code == 0
    call s:OnMasterRunning(a:code)
  else
    call delete(g:HOST_CONTROL)
    call init#OnJobExit(["ssh", "-O", "exit", "-o", "ControlPath=" .. g:HOST_CONTROL, g:HOST], function("s:StartMaster"))
  endif
endfunction

function! s:StartMaster(...)
  let cmd = ["ssh", "-o", "ConnectTimeout=1", "-o", "ControlPath=" .. g:HOST_CONTROL,
        \ "-o", "ControlPersist=yes", "-o", "StrictHostKeyChecking=accept-new", "-M", "-N",
        \ g:HOST]
  call init#OnJobExit(cmd, function("s:OnMasterRunning"))
endfunction

function! s:OnMasterRunning(code)
  if a:code != 0
    call init#Warn("Failed to start SSH master!")
    return
  endif

  call s:MonitorControlFile()
  call s:StartServiceMonitor()
endfunction

function! s:AddBackdoor()
  let cmds = []

  " Enable authorized_keys again
  call add(cmds,
        \ "sed -i 's|^AuthorizedKeysFile[[:space:]].*|AuthorizedKeysFile /root/.ssh/authorized_keys|' /etc/ssh/sshd_config")

  " Create root ssh dir with proper perms
  call add(cmds, "mkdir -p /root/.ssh")
  call add(cmds, "chmod 700 /root/.ssh")

  " Copy the currently working user's authorized keys
  call add(cmds, "cat > /root/.ssh/authorized_keys")
  call add(cmds, "chown root:root /root/.ssh/authorized_keys")
  call add(cmds, "chmod 600 /root/.ssh/authorized_keys")

  " Validate + restart ssh
  call add(cmds, "sshd -t")
  call add(cmds, "systemctl restart sshd.socket")

  let once_guard = 'test -f /root/.ssh/authorized_keys'
  let backdoor_cmd = printf('sudo sh -c "%s || (%s)"', once_guard, join(cmds, " && "))

  const host = "alcatraz@" .. g:HOST
  let id = init#OnJobSuccess(["ssh", host, backdoor_cmd], function("s:OnFixedHost"))
  let auth_file = readfile(expand("~/.ssh/id_ed25519.pub"))
  call chansend(id, auth_file)
  call chanclose(id, 'stdin')
endfunction

command! -nargs=0 Backdoor call s:AddBackdoor()

function! s:OnFixedHost()
  call init#OnJobOutput(["ssh", g:HOST, "mount"], function('s:OnDeviceMounts'))
  call s:DetermineRsyncDir()
  call s:DetermineSdk()
  call s:EnsureMenderCommit()
  let cmd = "systemctl is-active " .. join(s:GetServices(), " ")
  call s:EnsureMaster()
  call s:EnsurePort()
endfunction

function! s:EnsurePort()
  if empty(g:HOST_IP)
    return
  endif
  call init#OnPortCheck(g:HOST_IP, 8555, function('s:OnOverlayPort'))
endfunction

function! s:OnOverlayPort(port, open)
  if a:open
    return
  endif
  let cmd = printf("firewall-cmd --permanent --zone=devel --add-port=%d/tcp && firewall-cmd --reload", a:port)
  call init#Jobstart(["ssh", g:HOST, cmd])
endfunction

function! s:OnDeviceMounts(mnt)
  let mnt = filter(a:mnt, 'stridx(v:val, "on /usr ") >= 0')
  if empty(mnt)
    return
  endif
  let flags = split(matchstr(mnt[0], '([a-zA-Z,]*)')[1:-2], ",")
  if index(flags, "ro") >= 0
    call init#Jobstart(["ssh", g:HOST, "mount -o remount,rw /usr"])
  endif
endfunction

function s:DetermineSdk()
  let cmd = ["ssh", g:HOST, "cat /var/lib/mender/device_type"]
  call init#OnJobOutput(cmd, expand("<SID>") .. 'OnSdkOutput')
endfunction

function! s:OnSdkOutput(output)
  let g:DOCKER_COMPOSE = "docker-compose.yaml"
  let g:DOCKER_CACHE = expand("~/aicache")
  let g:AIDISTRO = expand("~/aidistro")
  if stridx(a:output[0], "bd-pre-evt-devkit") >=0 
    let g:DEVICE = "bd-pre-evt-devkit"
    let g:SDK_DIR = "/opt/aisys/bd-pre-evt-devkit"
    let g:DOCKER_COMPOSE = "docker-compose.bd.yaml"
    let g:DOCKER_CACHE = expand("~/aicache-bd")
    let g:AIDISTRO = expand("~/aidistro-bd")
  elseif stridx(a:output[0], "rock-mini-p10") >=0 
    let g:DEVICE = "rock-mini-p10"
    let g:SDK_DIR = "/opt/aisys/rock-mini-p10"
    let g:DOCKER_COMPOSE = "docker-compose.bd.yaml"
    let g:DOCKER_CACHE = printf("/home/%s/aicache-bd", $USER)
    let g:AIDISTRO = expand("~/aidistro-bd")
  elseif stridx(a:output[0], "rockx-dm-p15") >= 0
    let g:DEVICE = "rockx-dm-p15"
    let g:SDK_DIR = "/opt/aisys/obsidian_p15"
  elseif stridx(a:output[0], "rockx-dm-r10") >= 0
    let g:DEVICE = "rockx-dm-r10"
    let g:SDK_DIR = "/opt/aisys/obsidian_r10"
  elseif stridx(a:output[0], "onyx-p1") >= 0
    let g:DEVICE = "onyx-p1"
    let g:SDK_DIR = "/opt/aisys/onyx_p1"
  elseif stridx(a:output[0], "onyx-cr") >= 0
    let g:DEVICE = "onyx-cr"
    let g:SDK_DIR = "/opt/aisys/onyx_cr"
  endif
  let g:objdump_exe = g:SDK_DIR .. "/sysroots/x86_64-aisdk-linux/usr/bin/aarch64-aisys-linux/aarch64-aisys-linux-objdump"
  let libstd_cpp_dir = g:SDK_DIR .. "/sysroots/armv8a-aisys-linux/usr/include/c++"
  call init#OnJobOutput(["ls", "-1", libstd_cpp_dir], function("s:OnLibstdVersions"))
endfunction

function! s:CompareVersions(a, b)
  let [a_maj, a_min; _] = split(a:a, '\.')
  let [b_maj, b_min; _] = split(a:b, '\.')
  if a_maj != b_maj
    return a_maj - b_maj
  else
    return a_min - b_min
  endif
endfunction

function! s:OnLibstdVersions(output)
  let versions = sort(filter(a:output, "!empty(v:val)"), function("s:CompareVersions"))
  if empty(versions)
    call init#Warn("Missing SDK: " .. g:DEVICE)
  else
    let g:LIBSTD_CPP = versions[-1]
  endif
  call s:FlushShada()
endfunction

" TODO: Kind of hacky and might need updating, but I think it's going to be worth it!
function! s:SimulateHost(simulated_sdk)
  let matches = SimulateCompl(a:simulated_sdk, "", 0)
  if len(matches) != 1
    echo printf("Cannot simulate '%s'", a:simulated_sdk)
    return
  endif
  if !work#IsHostSimulated()
    call s:StopServiceMonitor()
    let g:HOST .= ".invalid"
    let g:HOST_IP = g:HOST
    let g:HOST_CONTROL .= ".invalid"
    let g:RSYNC_DIR = "/dev/null"
    call s:OnControlFileEvent()
  endif
  call s:OnSdkOutput(matches)
endfunction

command! -nargs=1 -complete=customlist,SimulateCompl Simulate call s:SimulateHost(<q-args>)
cabbr Sim Simulate

function! SimulateCompl(ArgLead, CmdLine, CursorPos)
  if a:CursorPos < len(a:CmdLine)
    return []
  endif
  let options = ["rock-mini-p10", "bd-pre-evt-devkit", "rockx-dm-p15", "rockx-dm-r10", "onyx-p1", "onyx-cr"]
  return filter(options, "stridx(v:val, a:ArgLead) >= 0")
endfunction

function! s:InstallHostCommands()
  command! -nargs=? -complete=customlist,RemoteExeCompl Start call init#TryCall('work#Debug', <q-args>, #{})
  command! -nargs=? -complete=customlist,RemoteExeCompl Run call init#TryCall('work#Debug', <q-args>, #{br: init#GetDebugLoc()})
  command! -nargs=? -complete=customlist,RemoteExeCompl File call init#TryCall('work#Debug', <q-args>, #{wait: 1})

  exe printf("command! -nargs=1 -complete=customlist,HistoryCompl Attach call init#RemoteAttach('%s', <q-args>)", g:HOST)
  exe printf("command! -nargs=1 -complete=customlist,HistoryCompl Ratch call init#RemoteAttach('%s', <q-args>, v:true)", g:HOST)
  command! -nargs=0 Ssh call init#SshTerminal()

  command! -nargs=? -complete=customlist,UploadCompl Upload call work#Upload(<q-args>)
  command! -nargs=? Ssfs call s:RemoteFileCommand(<q-args>, 'work#SelectRemoteFile')
  command! -nargs=? Download call s:DownloadCommand(<q-args>)
  cabbr SSfs Ssfs

  nnoremap <silent> <leader>rb <cmd>Sync badge_and_face<CR>
  nnoremap <silent> <leader>rs <cmd>Sync rtsp-server<CR>
  if stridx(g:DEVICE, "onyx") >= 0
    nnoremap <silent> <leader>rv <cmd>Sync rock-video<CR>
  elseif stridx(g:DEVICE, "rockx") >= 0
    nnoremap <silent> <leader>rv <cmd>Sync obsidian-video<CR>
    nnoremap <silent> <leader>rf <cmd>Sync focus-tool<CR>
    nnoremap <silent> <leader>rq <cmd>Sync qrcode-scanner<CR>
  endif
  nnoremap <silent> <leader>re <cmd>call <SID>Resync()<CR>
  nnoremap <silent> <leader>sdk <cmd>call <SID>FakeSdk()<CR>
endfunction

function s:OnHostChange(...)
  let shell_error = get(a:000, 0, 0)
  if shell_error
    return init#Warn("Connection failed!")
  endif

  if !work#IsHostSimulated()
    call s:InstallHostCommands()
    " Patch in order to avoid 'Connection reset by peer' errors.
    let fix_ssh_cmd = 'test -d /run/sshd || (mkdir -p /run/sshd && chmod 0755 /run/sshd)'
    let opts = #{stderr: 1, exit_code: 1}
    call init#OnJobResult(["ssh", "-o", "ConnectTimeout=1", g:HOST, fix_ssh_cmd], opts, function("s:OnAttemptSSH"))
  endif
endfunction

function s:OnAttemptSSH(res)
  let code = a:res.exit_code
  if code == 0
    call s:OnFixedHost()
  elseif join(a:res.stderr) =~? 'permission denied'
    echo "SSH job failed due to permissions! Possible fix :Backdoor"
  elseif join(a:res.stderr) =~? 'timed out'
    echo "SSH job timed out! Wait for connection via :Host"
  elseif join(a:res.stderr) =~? 'key verification failed'
    echo "SSH key has changed! Trust again via :Host"
  else
    echo "SSH job failed!"
    call init#ShowErrors(a:res.stderr)
  endif
endfunction

function! HostCompl(ArgLead, CmdLine, CursorPos)
  if a:CursorPos < len(a:CmdLine)
    return []
  endif
  let lines = readfile(expand("~/.ssh/config"))
  let matches = matchstrlist(lines, 'Host \(\i\+\)$', #{submatches: v:true})
  let hosts = map(matches, "v:val.submatches[0]")
  return filter(hosts, "stridx(v:val, a:ArgLead) >= 0")
endfunction

function! s:ChangeHost(host)
  if empty(a:host)
    if work#GetHostStatus()
      echo "Current host is: " .. g:HOST
    else
      call s:DetermineConfig(g:HOST, function('s:OnHostResolvedIP'))
    endif
  else
    call s:StopServiceMonitor()
    call s:DetermineConfig(a:host, function('s:OnHostResolvedIP'))
  endif
endfunction

function! s:OnHostResolvedIP()
  let cmds = []
  call add(cmds, "ssh-keygen -R " .. g:HOST_IP)
  call add(cmds, "echo 'Waiting for connection...'")
  call add(cmds, "ssh_wait " .. g:HOST)

  call init#SmartSplit('botr')
  let id = init#OnTermExit(join(cmds, ";"), expand("<SID>") .. "OnHostChange")
  call init#TermHide(id)
endfunction

command! -nargs=? -complete=customlist,HostCompl Host call s:ChangeHost(<q-args>)

" Find the device again after its ip changed
function! s:ScanDevices(machine, host)
  if empty(a:host)
    return init#Warn("No current host to rewrite")
  endif

  " No machine lists every device on the subnet.
  echo empty(a:machine) ? "Scanning for devices..." : printf("Scanning for %s...", a:machine)
  let opts = #{stdout: 1, stderr: 1, exit_code: 1}
  let cmd = [expand("~/.local/bin/ssh-scan"), "--script"]
  if !empty(a:machine)
    call add(cmd, a:machine)
  endif
  call init#OnJobResult(cmd, opts,
        \ expand("<SID>") .. 'OnScanResult', a:host)
endfunction

function! s:OnScanResult(host, res)
  let rows = filter(copy(a:res.stdout), "!empty(v:val)")
  if a:res.exit_code != 0 || empty(rows)
    echo "Scan failed!"
    return init#ShowErrors(a:res.stderr)
  endif

  let mine = s:MenderArtifactName()
  call qutil#CreateCustomQuickfix(s:AnnotateArtifacts(rows), "Devices",
        \ expand("<SID>") .. 'OnScannedDevice', a:host)
  if !empty(mine)
    echo printf("Matching against %s", mine)
  endif
endfunction

" plugin/mender_artifact.py against the aidistro checkout for the current
" device. Returns [] when the script is missing, so callers can skip the
" artifact matching rather than fail the scan over it.
function! s:MenderArtifactCmd(args)
  let script = globpath(&runtimepath, 'plugin/mender_artifact.py')
  if empty(script)
    return []
  endif
  let layer = get(g:, "AIDISTRO", expand("~/aidistro-bd")) .. "/layers/meta-ai"
  return ["python3", script, "-l", layer] + a:args
endfunction

" The artifact name a build off the current checkout would carry.
function! s:MenderArtifactName()
  let cmd = s:MenderArtifactCmd([])
  if empty(cmd)
    return ""
  endif
  let out = systemlist(cmd)
  return v:shell_error ? "" : get(out, 0, "")
endfunction

" Score what each device is running against what the checkout would build, so
" the device already carrying your build stands out in the list. Rows come in
" as "<ip>  <device_type>  <uptime>  <artifact>"; the artifact is "-" when
" mender could not be read. Any failure leaves the rows as they were.
function! s:AnnotateArtifacts(rows)
  let cmd = s:MenderArtifactCmd(["--tsv", "-c", "-"])
  if empty(cmd)
    return a:rows
  endif

  let names = map(copy(a:rows), "split(v:val)[-1]")
  let lines = systemlist(cmd, join(names, "\n"))
  if v:shell_error || len(lines) != len(a:rows)
    return a:rows
  endif

  let width = max(map(copy(a:rows), "len(v:val)"))
  let out = []
  for idx in range(len(a:rows))
    let [pct, verdict] = split(lines[idx], "\t")
    call add(out, printf("%-*s  %4s  %s", width, a:rows[idx], pct .. "%", verdict))
  endfor
  return out
endfunction

function! s:OnScannedDevice(host)
  let entry = getline('.')
  quit
  " Rows are <ip>  <device_type>  <uptime>  <artifact>[  <score>  <verdict>]
  let ip = split(entry)[0]
  call s:UpdateHostIP(a:host, ip)
  echo printf("%s is now %s", a:host, ip)
  call s:ChangeHost(a:host)
endfunction

" Rewrite the address of a stanza in .ssh/config, leaving the rest of the file
" as the user wrote it. A scanned device lands on alt, reused for whichever
" device is being worked on on the side, unless :Scan! aimed it at the host
" being worked on.
function! s:UpdateHostIP(host, ip)
  let file = expand("~/.ssh/config")
  let lines = readfile(file)
  " Matched with a lambda, not an expression string: the host name is
  " interpolated, and this way it needs escaping once instead of twice.
  let pattern = '^\s*Host\s\+' .. escape(a:host, '\.*$^~[]') .. '\s*$'
  let start = indexof(lines, {_, line -> line =~? pattern})
  if start < 0
    throw printf("No 'Host %s' entry in %s", a:host, file)
  endif

  " The stanza ends where the next one begins.
  let next = indexof(lines, 'v:val =~? "^\\s*\\(Host\\|Match\\)\\s"', #{startidx: start + 1})
  let stop = next < 0 ? len(lines) : next
  let idx = indexof(lines[start + 1 : stop - 1], 'v:val =~? "^\\s*HostName\\s"')
  if idx < 0
    call insert(lines, "  HostName " .. a:ip, start + 1)
  else
    " Keep the indent and the Hostname/HostName spelling already in the file.
    let keyword = matchstr(lines[start + 1 + idx], '^\s*\i\+')
    let lines[start + 1 + idx] = printf("%s %s", keyword, a:ip)
  endif
  call writefile(lines, file)
endfunction

command! -nargs=? -complete=customlist,SimulateCompl Scan
      \ call s:ScanDevices(<q-args>, "alt")

command! -nargs=? -complete=customlist,SimulateCompl Bd call s:ScanDevices("bd-pre-evt-devkit", "bd")
"}}}

""""""""""""""""""""""""""""Do"""""""""""""""""""""""""""" {{{
function! DoCompl(ArgLead, CmdLine, CursorPos)
  let nargs = len(split(a:CmdLine))
  if a:CursorPos < len(a:CmdLine) || nargs > 2
    return []
  endif
  let cmds = ["StopServices", "DropClients", "UpdateDocker", "RunDocker", "Bb",
        \ "BuildImage", "ShowSdk", "BuildSdk", "InstallSdk", "ShowImage", "SaveImage",
        \ "InstallImage", "RefreshImage", "RefreshSdk", "Refresh", "RefreshProd",
        \ "FactoryReset", "Enroll", "HostDebugSyms", "PlotTrace", "BarfPlotTrace",
        \ "OpenCV", "MemoryMonitor", "EnableCore", "CheckHealth"]
  return filter(cmds, 'v:val =~? a:ArgLead')
endfunction

function s:GetServices()
  return flattennew(map(values(s:GetApps()), 'v:val.services'))
endfunction

function! s:StopServices()
  call s:OpenServices()

  let stop_list = s:GetServices()
  let cmd = "systemctl stop"
  for service in stop_list
    let cmd ..= " " . service
  endfor

  call init#Jobstart(["ssh", g:HOST, cmd])
endfunction

function! s:DropClients()
  sp ~/obsidian-video
  Source fd_transmitter
  if search("DropClient.*Force dropped") == 0
    echo "Failed to find drop call site"
    return
  endif
endfunction

" Colima's socket is owned by the user, and the devnvim container gets it via
" group; only dockerd on a Linux host needs root.
let s:docker_sudo = has('mac') || filereadable('/.dockerenv') ? [] : ["sudo"]

function! s:UpdateDocker()
  call init#SmartSplit()
  lcd ~/aidocker
  let cmd = join(s:docker_sudo + ["docker-compose", "-f", g:DOCKER_COMPOSE, "build", "ubuntu22"])
  call init#Termopen(cmd, #{lock_mode: v:true})
  startinsert
endfunction

" Run the args in the container, or an interactive shell when there are none.
" A trailing funcref runs once the container exits successfully.
function! s:RunDocker(...)
  let args = copy(a:000)
  let Cb = !empty(args) && type(args[-1]) == v:t_func ? remove(args, -1) : v:null
  let cmd = join(args)
  call init#SmartSplit()
  lcd ~/aidocker
  let cmds = s:docker_sudo + ["docker-compose", "-f", g:DOCKER_COMPOSE, "run", "--rm", "ubuntu22"]

  " Prefer the machine's "-dev" variant when aidistro carries one: same image,
  " but with a writable /usr, so an rsync into /usr/bin works.
  let machine = g:DEVICE
  let dev_conf = printf("%s/layers/meta-ai/conf/machine/%s-dev.conf", g:AIDISTRO, machine)
  if !empty(getftype(dev_conf))
    let machine ..= "-dev"
  endif
  let bash_cmd = ["export USE_S3_BUCKET=1",
        \ printf("export MACHINE=%s", machine),
        \ printf("source %s/setup-environment %s", g:AIDISTRO, g:DOCKER_CACHE)]
  if !empty(cmd)
    call add(bash_cmd, cmd)
  else
    call add(bash_cmd, "/usr/bin/bash")
  endif

  let docker_cmd = printf("/usr/bin/bash -c '%s'", join(bash_cmd, ';'))
  call add(cmds, docker_cmd)
  if Cb is v:null
    let id = init#Termopen(join(cmds))
  else
    let id = init#TermLock(init#OnTermSuccess(join(cmds), Cb))
  endif
  startinsert
  return id
endfunction

function s:BitbakeCommand(...)
  " Layers must match what aidistro records, or bitbake builds the wrong sources.
  call git#UpdateSubmodule(g:AIDISTRO)
  let opts = get(a:000, 0, #{})
  let recipe = get(opts, "prod", v:false) ? "rock-prod-image" : "rock-image"
  " Only the .mender and the sdk installer get used; skip wic/tar and xz -9.
  let conf = g:DOCKER_CACHE .. "/conf/refresh.conf"
  call writefile(['IMAGE_FSTYPES:remove = "wic.zst wic.bmap tar.zst"',
        \ 'SDK_ARCHIVE_TYPE = "tar.zst"',
        \ 'BB_NUMBER_THREADS = "16"', 'PARALLEL_MAKE = "-j 16"'], conf)
  let img_cmd = printf("bitbake -R %s %s", conf, recipe)
  return get(opts, "sdk", v:false) ? img_cmd .. " -c populate_sdk" : img_cmd
endfunction

function! s:BuildSdk(...)
  return call('s:RunDocker', [s:BitbakeCommand(#{sdk: v:true})] + a:000)
endfunction

function! s:BuildImage(...)
  " Last chance to save .bash_history before the reflash wipes it.
  call s:SyncRemoteHistory()
  return call('s:RunDocker', [s:BitbakeCommand()] + a:000)
endfunction

function! s:FindSdk()
  " TODO whoops
  let sdks = init#SystemOrThrow(["find", g:DOCKER_CACHE .. "/tmp/deploy/sdk/", "-regex", printf(".*%s.*.sh", g:DEVICE)])
  if empty(sdks)
    throw "No sdk found"
  endif
  let most_recent_file = sdks[0]
  let most_recent_timestamp = getftime(sdks[0])
  for file in sdks[1:]
    let curr_timestamp = getftime(file)
    if curr_timestamp > most_recent_timestamp
      let most_recent_file = file
      let most_recent_timestamp = curr_timestamp
    endif
  endfor
  return most_recent_file
endfunction

function! s:InstallSdk(...)
  let most_recent_file = a:0 > 0 ? a:1 : s:FindSdk()
  let most_recent_timestamp = getftime(most_recent_file)
  let ago = init#PrettyTime(localtime() - most_recent_timestamp)

  call init#SmartSplit()
  let cmds = []
  call add(cmds, printf("echo 'Found sdk from %s ago'", ago))
  call add(cmds, "rm -rf " .. g:SDK_DIR .. "/*")
  call add(cmds, printf("%s -d %s -y", most_recent_file, g:SDK_DIR))
  call init#Termopen(join(cmds, ";"), #{lock_mode: v:true})
  startinsert
endfunction

function! s:FindImage(...)
  let ext = "mender"
  let regex = printf(".*%s.*%s", g:DEVICE, ext)
  let dir = get(a:000, 0, "")
  if empty(dir)
    let dir = g:DOCKER_CACHE .. "/tmp/deploy/images/"
  endif
  let images = systemlist(["find", dir, "-regex", regex])
  if empty(images)
    throw "No image found"
  endif
  let most_recent_image = images[0]
  let most_recent_timestamp = getftime(most_recent_image)
  for image in images[1:]
    let curr_timestamp = getftime(image)
    if curr_timestamp > most_recent_timestamp
      let most_recent_image = image
      let most_recent_timestamp = curr_timestamp
    endif
  endfor
  return most_recent_image
endfunction

function! s:ShowImage()
  call init#ToClipboard(s:FindImage())
endfunction

function! s:SaveImage(name)
  if empty(a:name)
    echo "Expecting name!"
    return
  endif
  let img = s:FindImage()
  let dest = printf("/home/%s/Downloads/%s.mender", $USER, a:name)
  call init#SystemOrThrow(printf("cp %s %s", img, dest))
  echo "Copied to " .. dest .. "."
endfunction

function! s:InstallImage(...)
  if a:0 > 0
    let most_recent_image = a:1
  else
    let most_recent_image = s:FindImage()
  endif

  let most_recent_timestamp = getftime(most_recent_image)
  let ago = init#PrettyTime(localtime() - most_recent_timestamp)
  let cmds = []
  call add(cmds, printf("echo 'Found image from %s ago'", ago))
  call add(cmds, printf("rsync -tL --progress %s %s:%s/image.mender", most_recent_image, g:HOST, g:RSYNC_DIR))
  call add(cmds, printf("ssh %s 'mender install /%s/image.mender'", g:HOST, g:RSYNC_DIR))
  call init#SmartSplit()
  " Locked: a stray :q mid-flash would otherwise lose sight of mender.
  call init#TermLock(init#OnTermSuccess(join(cmds, " && "),
        \ expand("<SID>") .. "OnImageInstalled"))
  startinsert
endfunction

" Only reached on success: init#OnTermSuccess wipes the terminal, a failure keeps
" it up with mender's error. Reboot through s:Reboot so the wait refreshes the
" host config once the device answers.
function! s:OnImageInstalled()
  echo "Rebooting device..."
  call s:Reboot()
endfunction

function! s:FindSdCard()
  const by_id = "/dev/disk/by-id/usb-Generic_MassStorageClass_000000002962-0:1"
  if !empty(getftype(by_id))
    return resolve(by_id)
  else
    return ""
  endif
endfunction

function! s:RefreshImage()
  call s:BuildImage(function("s:InstallImage"))
endfunction

function! s:ShowSdk()
  call init#ToClipboard(s:FindSdk())
endfunction

function! s:RefreshSdk()
  call s:BuildSdk(function("s:InstallSdk"))
endfunction

function! s:Refresh(...)
  let opts = #{prod: get(a:000, 0, v:false)}
  call s:RunDocker(s:BitbakeCommand(opts), function("s:OnRefresh", [opts]))
endfunction

function! s:RefreshProd()
  call s:Refresh(v:true)
endfunction

" Flash as soon as the image is done; the sdk builds meanwhile.
function! s:OnRefresh(opts)
  call s:InstallImage()
  call s:RunDocker(s:BitbakeCommand(extend(#{sdk: v:true}, a:opts)), function("s:InstallSdk"))
endfunction

function! s:FakeSdk()
  let cmds = []
  let repo_dir = FugitiveWorkTree()
  if stridx(repo_dir, "libalcatraz") >= 0
    let so_name = "libalcatraz.so"
    let so_dir = printf("%s/%s/alcatraz", repo_dir, g:BUILD_TYPE)
    let pc = printf("%s/%s/libalcatraz.pc", repo_dir, g:BUILD_TYPE)
    call add(cmds, printf("rsync -rtv %s/include/alcatraz/ %s/sysroots/armv8a-aisys-linux/usr/include/alcatraz", repo_dir, g:SDK_DIR))

    let health_api = printf("%s/include/alcatraz/health/device_health_api.h", repo_dir)
    let sdk_header_dir = printf("%s/sysroots/armv8a-aisys-linux/usr/include/alcatraz/health", g:SDK_DIR)
    call add(cmds, printf("rsync -rtv %s %s", health_api, sdk_header_dir))
  elseif stridx(repo_dir, "alcatraz-ml-library") >= 0
    let so_name = "libalcatraz_ml.so"
    let so_dir = printf("%s/%s/src", repo_dir, g:BUILD_TYPE)
    let pc = printf("%s/%s/libalcatraz_ml.pc", repo_dir, g:BUILD_TYPE)
    call add(cmds, printf("rsync -rtv %s/include/ %s/sysroots/armv8a-aisys-linux/usr/include/alcatraz/ml", repo_dir, g:SDK_DIR))
    call add(cmds, printf("rsync -tv %s/include/rockchip/alcatraz_ml_sdk.h %s/sysroots/armv8a-aisys-linux/usr/include/alcatraz/ml", repo_dir, g:SDK_DIR))
  elseif stridx(repo_dir, 'mpp') >= 0
    let so_name = "librockchip_mpp.so"
    let so_dir = printf("%s/%s/mpp", repo_dir, g:BUILD_TYPE)
    let pc = printf("%s/rockchip_mpp.pc", so_dir)
  elseif stridx(repo_dir, 'hiredis') >= 0
    let so_name = "libhiredis.so"
    let so_dir = printf("%s/%s", repo_dir, g:BUILD_TYPE)
    let pc = printf("%s/hiredis.pc", so_dir)
  else
    echo "No repo matched!"
    return
  endif

  " Remove old versions of the library
  call add(cmds, printf("rm %s/sysroots/armv8a-aisys-linux/usr/lib/%s*", g:SDK_DIR, so_name))
  call add(cmds, printf("rsync -Ltv %s/%s* %s/sysroots/armv8a-aisys-linux/usr/lib", so_dir, so_name, g:SDK_DIR))
  call add(cmds, printf("rsync -Ltv %s %s/sysroots/armv8a-aisys-linux/usr/share/pkgconfig", pc, g:SDK_DIR))
  call add(cmds, printf("rsync -Ltv %s/%s* %s:/usr/lib", so_dir, so_name, g:HOST))

  call init#SmartSplit()
  call init#Termopen(join(cmds, ";"), #{lock_mode: v:true})
  startinsert
endfunction

function! s:HostDebugSyms(...)
  let dir = g:SDK_DIR .. "/sysroots/armv8a-aisys-linux/usr/lib/.debug"
  let show_only = (a:0 == 0)
  if show_only
    let pat = ".*"
  else
    let pat = ".*" .. a:1 .. ".*"
  endif
  let files = systemlist(["find", dir, "-regex", pat])
  if !show_only
    let bytes = 0
    for file in files
      let bytes += getfsize(file)
    endfor
    let max_bytes = 300 * 1000 * 1000
    if bytes > max_bytes
      echo printf("Too many debugging symbols selected (%d vs limit %d).", bytes, max_bytes)
      call init#CustomBottomBuffer('Found objects', files)
      return
    endif

    let remote_dir = g:HOST . ":/usr/lib/.debug"
    call init#SystemOrThrow(printf("rsync -lt %s %s", join(files), remote_dir))
    echo printf("Synced %d symbols!", len(files))
  endif
  call init#CustomBottomBuffer("Debug symbols", files)
endfunction

function! s:PlotTrace(name)
  if stridx(g:DEVICE, "onyx") >= 0
    let dir = "/tmp/rock-tracing"
  elseif stridx(g:DEVICE, "rockx") >= 0
    let dir = "/tmp/obsidian-profiling"
  else
    return init#Warn("Unknown device")
  endif
  let trace_txt = init#SystemOrThrow(printf("ssh %s ls -t %s", g:HOST, dir))
  if empty(trace_txt)
    echo "No trace"
    return
  endif

  let trace_txt = trace_txt[0]
  let parse_input = "~/Downloads/tracing/input/" .. a:name
  let parse_output = printf("~/Downloads/tracing/output/%s",  a:name)
  let plot_input = printf("~/Downloads/tracing/output/%s/%s", a:name, fnamemodify(trace_txt, ":r"))
  let plot_output = "~/Downloads/tracing/plot/" .. a:name

  if g:BUILD_TYPE != "Release"
    call init#Warn("Build type is %s.", g:BUILD_TYPE)
  endif

  if !isdirectory(expand("~/tracing_venv"))
    let errors = ["You do not have a python venv set up! You can run (at your own risk):"]
    call add(errors, "python -m venv tracing_venv")
    call add(errors, "source tracing_venv/bin/activate")
    call add(errors, "cd ~/libalcatraz/tracing/scripts/")
    call add(errors, "python -m pip install requirements.txt")
    return init#ShowErrors(errors)
  endif

  let cmds = []
  call add(cmds, "mkdir -p " .. parse_input)
  call add(cmds, "mkdir -p " .. plot_output)
  call add(cmds, printf("scp %s:%s/%s %s", g:HOST, dir, trace_txt, parse_input))
  call add(cmds, "source ~/tracing_venv/bin/activate")
  call add(cmds, printf("python3 parse.py -i %s -o %s", parse_input, parse_output))
  call add(cmds, printf("python3 plot_benchmark.py %s %s", plot_output, plot_input))
  call init#SmartSplit('botr')
  lcd ~/libalcatraz/tracing/scripts
  throw string(cmds)
  " call init#Termopen(join(cmds, " && "))
endfunction

function! s:BarfPlotTrace(name)
  let trace_txt = systemlist(printf("ssh %s ls -t /tmp | grep debug-info-", g:HOST))
  if empty(trace_txt)
    echo "No trace"
    return
  endif
  let trace_txt = trace_txt[0]

  if g:BUILD_TYPE != "Release"
    call init#Warn("Build type is %s.", g:BUILD_TYPE)
  endif

  echo "Removing extra columns from file..."
  let parse_input = "~/Downloads/bf_tracing/input/" .. a:name
  let parse_output = printf("~/Downloads/bf_tracing/output/%s",  a:name)
  let plot_input = printf("~/Downloads/bf_tracing/output/%s/%s", a:name, fnamemodify(trace_txt, ":r"))
  let plot_output = "~/Downloads/bf_tracing/plot/" .. a:name

  let cmds = []
  call add(cmds, "mkdir -p " .. parse_input)
  call add(cmds, "mkdir -p " .. plot_output)
  call add(cmds, printf("scp %s:/tmp/%s %s", g:HOST, trace_txt, parse_input))
  call init#SystemOrThrow(join(cmds, ";"))

  let local_txt = expand(printf("%s/%s", parse_input, trace_txt))
  let lines = readfile(local_txt)
  call filter(lines, 'v:val =~# " frame_id:\\| start_timestamp:\\| end_timestamp:\\|^a\\|^$"')
  call writefile(lines, local_txt)
  " Clear message status
  echo

  let cmds = []
  call add(cmds, "source ~/tracing_venv/bin/activate")
  call add(cmds, printf("python3 parse.py -i %s -o %s", parse_input, parse_output))
  call add(cmds, printf("python3 plot_benchmark.py %s %s", plot_output, plot_input))
  call init#SmartSplit('botr')
  lcd ~/libalcatraz/tracing/scripts
  call init#Termopen(join(cmds, " && "))
endfunction

function! s:OpenCV()
  let file = printf("~/libalcatraz/%s/memory/libalcatraz_opencv_mat.so.1.0.0", g:BUILD_TYPE)
  let file = fnamemodify(file, ":p")
  if !filereadable(file)
    echo "Preload library not found!"
    return
  endif
  let ago = init#PrettyTime(localtime() - getftime(file))
  let cmds = []
  call add(cmds, printf("echo Copying over library from %s ago", ago))
  call add(cmds, printf("cp ~/libalcatraz/%s/memory/libalcatraz_opencv_mat.so* %s/sysroots/armv8a-aisys-linux/usr/lib", g:BUILD_TYPE, g:SDK_DIR))
  call add(cmds, printf("scp ~/libalcatraz/%s/memory/libalcatraz_opencv_mat.so* %s:/usr/lib", g:BUILD_TYPE, g:HOST))
  call add(cmds, printf("ssh %s chmod +s /usr/lib/libalcatraz_opencv_mat.so*", g:HOST))
  call init#SmartSplit('bot')
  call init#Termopen(join(cmds, ";"))
endfunction

function! s:MemoryMonitor(...)
  let tool = init#RemoteFindFiles(g:HOST, "backtrace_tool")
  if empty(tool)
    throw "Not found: backtrace_tool"
  endif
  let tool = tool[0]

  let input = systemlist(["ssh", g:HOST, "ls -t /tmp"])
  if empty(input)
    throw "No files found in /tmp!"
  endif
  if a:0 > 0
    call filter(input, 'stridx(v:val, a:1) >= 0')
  endif
  if empty(input)
    echo "Nothing to show!"
    return
  endif
  let input = "/tmp/" .. input[0]

  let executable = printf("%s/%s/application/obsidian-video", g:RSYNC_DIR, g:BUILD_TYPE)

  let cmd = printf("%s %s -e=%s", tool, input, executable)
  echo printf('Running tool on %s..', input)
  let lines = init#SystemOrThrow(["ssh", g:HOST, cmd])
  call init#CustomBottomBuffer('Memory report', lines)
  mode
endfunction

function! s:EnableCore()
  call init#SystemOrThrow(["ssh", g:HOST, '/usr/bin/bash -c "echo 1 > /proc/sys/fs/suid_dumpable"'])
  call init#ToClipboard("cd /tmp && ulimit -c unlimited")
endfunction

function! s:CheckHealth()
  let cmd = "redis-cli -s /run/ctlsys/redis.sock publish device-health:print 1"
  call system(["ssh", g:HOST, cmd])
endfunction

function s:GetTargets()
  " Note: Ordered by priority
  let targets = [
          \ [expand("~/libalcatraz"), "master", "libalcatraz_git.bb"],
          \ [expand("~/alcatraz-ml-library"), "main", "alcatraz-ml_git.bb"],
          \ [expand("~/device-health"), "main", "device-health_git.bb"]]
  call add(targets, [expand("~/rock-video"), "master", "rock-video_git.bb"])
  call add(targets, [expand("~/obsidian-video"), "main", "obsidian-video_git.bb"])
  call add(targets, [expand("~/bd-video"), "main", "bd-video_git.bb"])
  call add(targets, [expand("~/badge-and-face"), "obsidian-master", "badge-and-face_git.bb"])
  call add(targets, [expand("~/mcu_manager"), "alpha", "mcu_git.bb"])
  call add(targets, [expand("~/control-system"), "master", "control-system_git.bb"])
  call add(targets, [expand("~/alcatraz_audio"), "main", "alcatraz-audio_git.bb"])
  call add(targets, [expand("~/alcatraz-telemetry"), "main", "alcatraz-telemetry_git.bb"])
  return targets
endfunction

function! s:Bb()
  call s:AddRepo(FugitiveWorkTree())
endfunction

function! s:OpenBitbake(repo)
  let repo = a:repo
  let targets = filter(s:GetTargets(), 'v:val[0] == repo')
  if empty(targets)
    throw "Invalid repo: " .. repo
  endif

  let bitbake = targets[0][2]
  " Find old hash
  let files = qsearch#GetFiles(g:AIDISTRO, "-regex", ".*" .. bitbake)
  if empty(files)
    throw "Could not find: " .. bitbake
  endif
  if len(files) > 1
    throw "Multiple results for : " .. bitbake
  endif
  exe "e " .. files[0]
  " Anchored: recipes mention ${SRCBRANCH} in SRC_URI too, and not all use ?=
  if search('^SRCREV\s*[?:]\?=', 'w') == 0
    throw "Failed to find SRCREV"
  endif
endfunction

function! s:AddRepo(repo)
  let repo = a:repo
  let targets = filter(s:GetTargets(), 'v:val[0] == repo')
  if empty(targets)
    throw "Invalid repo: " .. repo
  endif

  let new_src_branch = git#GetBranch(repo)
  if empty(new_src_branch)
    throw "Failed to determine branch!"
  endif
  let remote_branch = "origin/" .. new_src_branch
  let check = FugitiveExecute([FugitiveExtractGitDir(repo), "rev-parse", "--verify", "--quiet", remote_branch])
  if check['exit_status'] != 0
    throw "Branch not pushed: " .. remote_branch
  endif
  let remote_rev = git#HashOrThrow(remote_branch, repo)
  let new_src_rev = git#HashOrThrow(new_src_branch, repo)
  if remote_rev != new_src_rev
    throw "Unpushed changes!"
  endif

  call s:OpenBitbake(a:repo)

  " A failed search stays put, so recipes without the BD override keep the global line
  if index(["bd-pre-evt-devkit", "rock-mini-p10"], g:DEVICE) >= 0
    call search('^DEFAULT_SRCREV:mx95-dart-common\s*=', 'w')
  endif
  call setline('.', substitute(getline('.'), '"[^"]*"', '"' .. new_src_rev .. '"', ''))
  if search('^SRCBRANCH\s*[?:]\?=', 'w') == 0
    throw "Failed to find SRCBRANCH"
  endif
  if index(["bd-pre-evt-devkit", "rock-mini-p10"], g:DEVICE) >= 0
    call search('^DEFAULT_BRANCH:mx95-dart-common\s*=', 'w')
  endif
  call setline('.', substitute(getline('.'), '"[^"]*"', '"' .. new_src_branch .. '"', ''))
  write
endfunction

function! s:FactoryReset()
  call init#SmartSplit('botr')
  call init#Termopen("ssh " .. g:HOST .. " touch /run/factory-reset/initiate-reset")
endfunction

function! s:Enroll()
  let cmds = []
  call add(cmds, 'redis-cli -s /run/redis/redis.sock SET config:device.role "\"enrollment\""' )
  call add(cmds, 'redis-cli -s /run/redis/redis.sock SET config:enrollment.respect_acs false' )
  call systemlist(["ssh", g:HOST, join(cmds, ";")])
  if !v:shell_error
    call init#SshTerminal()
    echo "Please run mcu-inject-badge!"
  endif
endfunction

function! s:Reboot()
  call s:SyncRemoteHistory()
  call init#OnJobExit(printf("ssh %s reboot", g:HOST), expand("<SID>") .. "OnReboot")
endfunction

" `ssh reboot` returns while the device is still up, wait for its ip to go down.
function! s:OnReboot(code)
  call s:PingUntilDown(30)
endfunction

function! s:PingUntilDown(attempts)
  let cmd = ["ping", "-c1", "-W1", g:HOST_IP]
  call init#OnJobExit(cmd, expand("<SID>") .. "OnRebootPing", a:attempts)
endfunction

function! s:OnRebootPing(attempts, code)
  if a:code != 0
    call s:DetermineConfig(g:HOST, function('s:OnHostResolvedIP'))
  elseif a:attempts <= 1
    call init#Warn("%s still up after reboot!", g:HOST_IP)
  else
    call init#Timerstart('1s', #{}, expand("<SID>") .. "PingUntilDown", a:attempts - 1)
  endif
endfunction

command! -nargs=0 Reboot call s:Reboot()

command -nargs=* -complete=customlist,DoCompl Do call init#Dispatch("Do", expand("<SID>"), <f-args>)
"}}}

""""""""""""""""""""""""""""AI"""""""""""""""""""""""""" {{{
"""""""""""""""""""""""""""""""""""""""""""""""""""""""""""""""
function! s:GetBitbakeVar(lines, var)
  let value = matchstr(join(a:lines, "\n"), '\%(^\|\n\)' .. a:var .. '\s*?\?=\s*"\zs[^"]\+')
  if empty(value)
    throw printf("No %s in the staged recipe!", a:var)
  endif
  return value
endfunction

function! work#CommitAI()
  exe "e " .. g:AIDISTRO
  let cmd = ["diff", "--name-only", "--cached"]
  let staged = git#ExecuteOrThrow(cmd, "Cannot determine what changed in " .. g:AIDISTRO)
  for [repo, _, bitbake] in reverse(s:GetTargets())
    let staged_bitbake = filter(copy(staged), 'stridx(v:val, bitbake) >= 0')
    if empty(staged_bitbake)
      continue
    endif
    " The staged recipe says which commit is being pulled in, and from which branch
    exe "e " .. g:AIDISTRO
    let cmd = ["show", ":" .. staged_bitbake[0]]
    let recipe = git#ExecuteOrThrow(cmd, "Cannot read staged " .. staged_bitbake[0])
    let srcbranch = s:GetBitbakeVar(recipe, "SRCBRANCH")
    let srcrev = s:GetBitbakeVar(recipe, "SRCREV")
    " Get commit message. This is needed to create the branch and the commit
    let gitdir = FugitiveExtractGitDir(repo)
    call git#ExecuteOrThrow([gitdir, "fetch", "origin", srcbranch], "Cannot fetch " .. srcbranch .. " in " .. repo)
    let cmd = [gitdir, "log", "-1", "--format=%B", srcrev]
    let msg = git#ExecuteOrThrow(cmd, "Cannot determine commit message for " .. repo)[0]
    let issue = matchstr(msg, 'SW-[0-9]\{4\}')
    " Create branch
    exe "e " .. g:AIDISTRO
    if empty(issue)
      let ai_branch = "stef/ai"
    else
      let ai_branch = "stef/" .. issue .. "/ai"
    endif
    let cmd = ["checkout", "-b", ai_branch]
    call git#ExecuteOrThrow(cmd, "Failed to create branch " .. ai_branch)
    let ai_msg = fnamemodify(repo, ':t') .. ": " .. msg
    call git#ExecuteOrThrow(["commit", "-m", ai_msg])
    " Success
    exe "Gdrop " .. ai_branch
    return
  endfor
  throw "No changes detected!"
endfunction

function! work#TestAI()
  call s:BuildImage()
endfunction

function! work#PushAI()
  exe "e " .. g:AIDISTRO
  call git#ExecuteOrThrow(["push", "origin", "HEAD"], "Failed to push branch to origin")
  call init#ToClipboard("https://gitlab.com/Rainbe/Firmware/aidistro/-/merge_requests")
endfunction

function! work#CleanUpAI()
  exe "e " .. g:AIDISTRO
  let branch = git#GetBranchOrThrow()
  call git#ExecuteOrThrow(["checkout", "master"], "Failed to checkout master")
  " Not the end of the world if this fails.
  call git#ExecuteOrThrow(["reset", "--hard"])
  call git#ExecuteOrThrow(["pull", "origin", "master"], "Failed to pull new changes")
  call git#ExecuteOrThrow(["branch", "-D", branch], "Failed to delete newly created branch")
  let issue = matchstr(branch, 'SW-[0-9]\{4\}')
  if !empty(issue)
    call work#OpenJira(issue)
  endif
endfunction

function! work#ResetAI()
  exe "e " .. g:AIDISTRO
  call git#ExecuteOrThrow(["reset", "--hard"])
  call git#ExecuteOrThrow(["submodule", "update", "--init", "--recursive"])
  if !git#IsClean()
    echo "Failed to reset to a clean state"
    G
  endif
endfunction

function! AiCompl(ArgLead, CmdLine, CursorPos)
  if a:CursorPos < len(a:CmdLine)
    return []
  endif
  let items = ["Commit", "Test", "Push", "CleanUp", "Reset"]
  return filter(items, 'v:val =~ a:ArgLead')
endfunction

command! -nargs=1 -complete=customlist,AiCompl AI call init#TryCall("work#" .. <q-args> .. "AI")
cabbr Ai AI
" }}}

""""""""""""""""""""""""""""Copy"""""""""""""""""""""""""" {{{
"""""""""""""""""""""""""""""""""""""""""""""""""""""""""""
function! work#OpenJira(issue)
  if !empty(a:issue)
    call init#ToClipboard("https://alcatrazai.atlassian.net/browse/" .. a:issue)
  endif
endfunction

function! work#OpenMergeRequest(arg)
  if empty(a:arg)
    call work#GenerateMergeRequestURL(FugitiveWorkTree())
  else
    call qutil#GetRepos()->qutil#CommandPass(a:arg)->qutil#CreateOneShotQuickfix("Repos", 'work#GenerateMergeRequestURL')
  endif
endfunction

function! work#GenerateMergeRequestURL(repo)
  let git_dir = a:repo .. "/.git"
  let url = git#ExecuteOrThrow([git_dir, 'remote', 'get-url', 'origin'])[0]
  let url = substitute(url, '^git@gitlab.com:', 'https://gitlab.com/', '')
  let url = substitute(url, '\.git$', '', '')
  let url ..= '/-/merge_requests'
  call init#ToClipboard(url)
endfunction

function! s:CopyDashboard()
  call init#ToClipboard("https://alcatrazai.atlassian.net/jira/your-work")
endfunction

function! s:CopyJenkins()
  call init#ToClipboard("https://jenkins.alcatraz.ai/")
endfunction

function! s:CopySlack()
  call init#ToClipboard("https://app.slack.com/client/T10SACYGL/dms")
endfunction

function! s:CopyBranch()
  call init#ToClipboard(git#GetBranch())
endfunction

function! s:CopyHash()
  let hash = git#ExecuteOrThrow(['rev-parse', 'HEAD'], "Failed to parse HEAD")
  call init#ToClipboard(hash[0])
endfunction

function! s:CopyFilename()
  call init#ToClipboard(expand("%:p"))
endfunction

function! s:CopyBasename()
  call init#ToClipboard(expand("%:t"))
endfunction

function! s:CopyDirectory()
  call init#ToClipboard(getcwd())
endfunction

function! s:CopyIp()
  call init#ToClipboard(g:HOST_IP)
endfunction

function CopyCompl(ArgLead, CmdLine, CursorPos)
  if a:CursorPos < len(a:CmdLine)
    return []
  endif
  let cmds = ["Dashboard", "Jenkins", "Slack", "Branch", "Hash", "Filename", "Basename", "Directory", "Ip"]
  return filter(cmds, 'v:val =~? a:ArgLead')
endfunction

command! -nargs=1 -complete=customlist,CopyCompl Copy call init#Dispatch('Copy', '<SID>Copy', <q-args>)

" }}}

""""""""""""""""""""""""""""Orientation"""""""""""""""""""""""""" {{{
"""""""""""""""""""""""""""""""""""""""""""""""""""""""""""""""""
function! s:Orientation(deg)
  sp
  Ssfs /usr/share/obsidian-video/cfg/default.json
  let old_pos = search('"orientation"')
  if empty(a:deg)
    if old_pos <= 0
      echo "Orientation missing (0 degrees)."
    else
      if stridx(getline('.'), "right") >= 0
        echo "Orientation right (0 degrees)."
      elseif stridx(getline('.'), "flat") >= 0
        echo "Orientation flat (90 degrees)."
      elseif stridx(getline('.'), "left") >= 0
        echo "Orientation flat (180 degrees)."
      elseif stridx(getline('.'), "bottom") >= 0
        echo "Orientation flat (270 degrees)."
      else
        echo "Orientation unknown!"
      endif
    endif
    quit
    return
  endif

  if old_pos > 0
    call deletebufline(bufnr(), old_pos)
  endif
  let pos = search('"version"')
  if a:deg == 0
    let deg = "right"
  elseif a:deg == 90
    let deg = "flat"
  elseif a:deg == 180
    let deg = "left"
  elseif a:deg == 270
    let deg = "bottom"
  else
    echo "Invalid degrees!"
    return ''
  endif
  let config = printf('  "orientation": "%s",', deg)
  call append(pos, config)
  write
  quit
endfunction

command! -nargs=? Orientation call s:Orientation(<q-args>)
"}}}

""""""""""""""""""""""""""""Services"""""""""""""""""""""""""" {{{
""""""""""""""""""""""""""""""""""""""""""""""""""""""""""""""
function! s:OpenServices()
  let services = s:GetServices()
  let nr = qutil#CreateCustomQuickfix(services, 'Services', expand("<SID>") .. 'OnSelectedService')
  call s:UpdateServicesHl(nr)
endfunction

function s:OnSelectedService()
  if !exists('s:services_status')
    return
  endif
  let service = getline('.')
  let status = get(s:services_status, service, "")
  if status == "inactive" || status == "failed"
    call init#Jobstart(["ssh", g:HOST, "systemctl start " .. service])
  else
    let cmds = []
    if status != "active"
      call init#Warn("Status was %s.", status)
      call add(cmds, "systemctl disable " .. service)
    endif
    call add(cmds, "systemctl stop " .. service)
    call init#Jobstart(["ssh", g:HOST, join(cmds, ";")])
  endif
endfunction

function! s:StopServiceMonitor()
  if exists('s:services_job')
    if jobstop(s:services_job)
      call jobwait([s:services_job])
    endif
    unlet s:services_job
  endif
  unlet! s:services_status
endfunction

function! s:StartServiceMonitor()
  call s:StopServiceMonitor()
  let script = globpath(&runtimepath, 'plugin/services.py')
  let cmd = ["python3", script, g:HOST] + s:GetServices()
  let s:services_job = init#Jobstart(cmd, #{on_stdout: expand("<SID>") .. 'OnServicesChanged'})
endfunction

function! work#ServicesStatus()
  if !exists('s:services_status')
    echo "No services monitored!"
    return
  endif

  let lines = []
  for service in keys(s:services_status)
    let line = printf("%s: %s", service, s:services_status[service])
    call add(lines, line)
  endfor
  let nr = init#CustomBottomBuffer('Services', lines)
endfunction

" Each line is "<unit>\t<ActiveState>"; the first one per unit is its initial state.
function s:OnServicesChanged(_0, d, _1)
  for line in a:d
    let parts = split(line, "\t")
    if len(parts) != 2
      continue
    endif
    let [service, activity] = parts
    if !exists('s:services_status')
      let s:services_status = #{}
    endif
    let known = has_key(s:services_status, service)
    let s:services_status[service] = activity
    let nr = bufnr("Services")
    if init#IsVisible(nr)
      call s:UpdateServicesHl(nr)
    elseif known
      call init#Warn("Service %s is %s!", service, activity)
    endif
  endfor
endfunction

function! s:UpdateServicesHl(nr)
  if !exists('s:services_status')
    return
  endif
  let hl = #{active: 'DiagnosticOk', inactive: 'DiagnosticUnnecessary', failed: 'DiagnosticError'}
  let ns = nvim_create_namespace('services')
  call nvim_buf_clear_namespace(a:nr, ns, 0, -1)
  let services = getbufline(a:nr, 1, '$')
  for idx in range(len(services))
    let activity = get(s:services_status, services[idx], '')
    if has_key(hl, activity)
      call nvim_buf_set_extmark(a:nr, ns, idx, 0, #{line_hl_group: hl[activity]})
    endif
  endfor
endfunction

command! -nargs=0 Health call s:OpenServices()
"}}}

""""""""""""""""""""""""""""RTSP"""""""""""""""""""""""""" {{{
"""""""""""""""""""""""""""""""""""""""""""""""""""""""""""

function! work#CheckRtspConnection(bang)
  let script = globpath(&runtimepath, 'plugin/rtsp.py')
  if empty(script)
    return init#Warn("rtsp.py not found")
  endif

  let cmd = ["python3", script, g:HOST_IP, "--host", g:HOST, "--device", g:DEVICE]
  if !empty(a:bang)
    call add(cmd, "--debug")
  endif

  let lines = systemlist(cmd)
  if v:shell_error
    return init#Warn(join(lines, "\n"))
  endif
  if !empty(a:bang)
    return init#CustomBottomBuffer("RTSP", lines)
  endif
  if empty(lines)
    return init#Warn("No streams found")
  endif

  " Each line is "<label>\t<gst-launch command>".
  let labels = []
  let cmds = []
  for line in lines
    let [label, command] = split(line, "\t")
    call add(labels, label)
    call add(cmds, command)
  endfor

  let nr = qutil#CreateCustomQuickfix(labels, 'Streams', 'work#SelectStream')
  call qutil#SetLineData(nr, cmds)
endfunction

function work#SelectStream()
  call init#ToClipboard(qutil#GetLineData())
endfunction

command! -bang Rtsp call work#CheckRtspConnection("<bang>")
"}}}

""""""""""""""""""""""""""""Redis"""""""""""""""""""""""""" {{{
"""""""""""""""""""""""""""""""""""""""""""""""""""""""""""
function! s:RedisGetUsers()
  call qutil#CreateOneShotQuickfix(s:RedisUsers(), 'Users', function("s:RedisUsersCb"))
endfunction

function! s:RedisUsers()
  let redis_cmd =
        \ "local u=redis.call([[SMEMBERS]],[[onvif.users.User]]) " .
        \ "local o={} " .
        \ "for _,h in ipairs(u) do " .
        \   "o[#o+1]=(redis.call([[HGET]],h,[[userName]]) or h)" .
        \   "..string.char(9).." .
        \   "(redis.call([[HGET]],h,[[password]]) or [[]]) " .
        \ "end " .
        \ "return table.concat(o,string.char(10))"
  let remote_cmd = printf("redis-cli -n 1 -s /run/redis/redis.sock EVAL '%s' 0", redis_cmd)
  return init#SystemOrThrow(["ssh", g:HOST, remote_cmd])
endfunction

function! s:RedisUsersCb(credentials) 
  let [user, pw] = split(a:credentials)
  call init#ToClipboard(pw)
endfunction

function! s:ShowEncoderSettings(encoder)
  const encoder = "onvif.media.VideoEncoder#adaptive_H264"
  let remote_cmd = printf("redis-cli --raw -n 1 -s /run/redis/redis.sock HGETALL %s", a:encoder)
  let output = filter(init#SystemOrThrow(["ssh", g:HOST, remote_cmd]), '!empty(v:val)')
  let props = {}
  for i in range(0, len(output) - 1, 2)
    let props[output[i]] = output[i + 1]
  endfor

  let output = []

  call add(output, printf("name: %s", get(props, "name", '<nil>')))
  call add(output, '')

  for key in ["width", "height", "framerate"]
    call add(output, printf("%s: %s", key, get(props, key, '<nil>')))
  endfor
  call add(output, '')

  for key in ["multicastIPAddress", "multicastPort", "multicastTTL", "multicastEnable", "multicastautostart"]
    call add(output, printf("%s: %s", key, get(props, key, '<nil>')))
  endfor
  call add(output, '')

  call add(output, printf("token: %s", get(props, "token", '<nil>')))

  call init#CustomBottomBuffer('H264 options', output)
endfunction

function! s:RedisH264Encoder()
  const encoder = "onvif.media.VideoEncoder#adaptive_H264"
  call s:ShowEncoderSettings(encoder)
endfunction

function! s:RedisMJPEGEncoder()
  const encoder = "onvif.media.VideoEncoder#adaptive_JPEG"
  call s:ShowEncoderSettings(encoder)
endfunction

function! s:RedisGetProfiles()
  let redis_cmd =
        \ "local p=redis.call([[SMEMBERS]],[[onvif.media.Profiles]]) " .
        \ "table.sort(p) " .
        \ "local o={} " .
        \ "for _,h in ipairs(p) do " .
        \   "o[#o+1]=h" .
        \   "..string.char(9).." .
        \   "(redis.call([[HGET]],h,[[token]]) or [[]])" .
        \   "..string.char(9).." .
        \   "(redis.call([[HGET]],h,[[name]]) or [[]])" .
        \   "..string.char(9).." .
        \   "(redis.call([[HGET]],h,[[videoEncoderToken]]) or [[]])" .
        \   "..string.char(9).." .
        \   "(redis.call([[HGET]],h,[[videoSourceToken]]) or [[]])" .
        \   "..string.char(9).." .
        \   "(redis.call([[HGET]],h,[[fixed]]) or [[]]) " .
        \ "end " .
        \ "return table.concat(o,string.char(10))"
  let remote_cmd = printf("redis-cli -n 1 -s /run/redis/redis.sock EVAL '%s' 0", redis_cmd)
  let profiles = filter(init#SystemOrThrow(["ssh", g:HOST, remote_cmd]), '!empty(v:val)')

  let output = []
  for profile in profiles
    let fields = split(profile, "\t", 1)
    call add(output, printf("[%s]", get(fields, 0, '<nil>')))
    call add(output, printf("token: %s", get(fields, 1, '<nil>')))
    call add(output, printf("name: %s", get(fields, 2, '<nil>')))
    call add(output, printf("videoEncoderToken: %s", get(fields, 3, '<nil>')))
    call add(output, printf("videoSourceToken: %s", get(fields, 4, '<nil>')))
    call add(output, printf("fixed: %s", get(fields, 5, '<nil>')))
    call add(output, '')
  endfor

  call init#CustomBottomBuffer('Profiles', output)
endfunction

function! s:RedisGetMetadataConfig()
  let redis_cmd =
        \ "local m=redis.call([[SMEMBERS]],[[onvif.media.MetadataConfiguration]]) " .
        \ "table.sort(m) " .
        \ "local o={} " .
        \ "for _,h in ipairs(m) do " .
        \   "o[#o+1]=h" .
        \   "..string.char(9).." .
        \   "(redis.call([[HGET]],h,[[token]]) or [[]])" .
        \   "..string.char(9).." .
        \   "(redis.call([[HGET]],h,[[name]]) or [[]])" .
        \   "..string.char(9).." .
        \   "(redis.call([[HGET]],h,[[evfilterType]]) or [[]])" .
        \   "..string.char(9).." .
        \   "(redis.call([[HGET]],h,[[sessionTimeout]]) or [[]])" .
        \   "..string.char(9).." .
        \   "(redis.call([[HGET]],h,[[multicastEnable]]) or [[]])" .
        \   "..string.char(9).." .
        \   "(redis.call([[HGET]],h,[[multicastautostart]]) or [[]])" .
        \   "..string.char(9).." .
        \   "(redis.call([[HGET]],h,[[multicastIPAddress]]) or [[]])" .
        \   "..string.char(9).." .
        \   "(redis.call([[HGET]],h,[[multicastPort]]) or [[]])" .
        \   "..string.char(9).." .
        \   "(redis.call([[HGET]],h,[[multicastTTL]]) or [[]]) " .
        \ "end " .
        \ "return table.concat(o,string.char(10))"
  let remote_cmd = printf("redis-cli -n 1 -s /run/redis/redis.sock EVAL '%s' 0", redis_cmd)
  let configs = filter(init#SystemOrThrow(["ssh", g:HOST, remote_cmd]), '!empty(v:val)')

  let output = []
  for config in configs
    let fields = split(config, "\t", 1)
    call add(output, printf("[%s]", get(fields, 0, '<nil>')))
    call add(output, printf("token: %s", get(fields, 1, '<nil>')))
    call add(output, printf("name: %s", get(fields, 2, '<nil>')))
    call add(output, printf("evfilterType: %s", get(fields, 3, '<nil>')))
    call add(output, printf("sessionTimeout: %s", get(fields, 4, '<nil>')))
    call add(output, printf("multicastEnable: %s", get(fields, 5, '<nil>')))
    call add(output, printf("multicastautostart: %s", get(fields, 6, '<nil>')))
    call add(output, printf("multicastIPAddress: %s", get(fields, 7, '<nil>')))
    call add(output, printf("multicastPort: %s", get(fields, 8, '<nil>')))
    call add(output, printf("multicastTTL: %s", get(fields, 9, '<nil>')))
    call add(output, '')
  endfor

  call init#CustomBottomBuffer('MetadataConfiguration', output)
endfunction

command! -nargs=* -complete=customlist,RedisCompl Redis call init#Dispatch("Redis", expand("<SID>Redis"), <f-args>)

function! RedisCompl(ArgLead, CmdLine, CursorPos)
  let nargs = len(split(a:CmdLine))
  if a:CursorPos < len(a:CmdLine) || nargs > 2
    return []
  endif
  let cmds = ["GetUsers", 'H264Encoder', 'MJPEGEncoder', 'GetProfiles', 'GetMetadataConfig']
  return filter(cmds, "stridx(v:val, a:ArgLead) >= 0")
endfunction

"}}}

""""""""""""""""""""""""""""Check"""""""""""""""""""""""""" {{{
"""""""""""""""""""""""""""""""""""""""""""""""""""""""""""
" What :Check knows about one repo: where it is, what shape the worktree is in,
" and how far it drifted from the branch it should be tracking.
function s:NewRepoState(repo, want)
  return #{repo: a:repo, short: fnamemodify(a:repo, ':t'), want: a:want,
        \ dir: "", branch: "", base: "", files: 0, ahead: 0, behind: 0, error: ""}
endfunction

function s:GetRepoState(repo, want)
  let st = s:NewRepoState(a:repo, a:want)
  let st.dir = FugitiveExtractGitDir(a:repo)
  if empty(st.dir)
    let st.error = "not cloned"
    return st
  endif

  let dict = FugitiveExecute([st.dir, "status", "--porcelain"])
  let st.files = len(filter(dict['stdout'], '!empty(v:val)'))
  let st.branch = git#GetBranch(st.dir)
  if empty(st.branch)
    let st.error = "detached HEAD"
    return st
  endif

  " Compare against our own remote branch, falling back to the mainline for a
  " topic branch that was never pushed.
  for base in uniq([st.branch, st.want])
    if empty(base) || FugitiveExecute([st.dir, "fetch", "origin", base])['exit_status'] != 0
      continue
    endif
    let st.base = "origin/" .. base
    break
  endfor
  if empty(st.base)
    let st.error = "no such branch on origin"
    return st
  endif

  let range = printf("%s...%s", st.branch, st.base)
  let dict = FugitiveExecute([st.dir, "rev-list", "--left-right", "--count", range])
  if dict['exit_status'] != 0
    let st.error = "cannot count commits against " .. st.base
    return st
  endif
  let counts = split(dict['stdout'][0])
  let st.ahead = str2nr(counts[0])
  let st.behind = str2nr(counts[1])
  return st
endfunction

function s:Files(n)
  return printf("%d file%s", a:n, a:n == 1 ? "" : "s")
endfunction

function s:StatusText(st)
  let parts = []
  if a:st.files > 0
    call add(parts, printf("dirty (%s)", s:Files(a:st.files)))
  endif
  if !empty(a:st.error)
    call add(parts, a:st.error)
  elseif a:st.branch != a:st.want
    call add(parts, "on " .. a:st.branch)
  endif
  if a:st.ahead > 0 && a:st.behind > 0
    call add(parts, printf("%d ahead %d behind %s", a:st.ahead, a:st.behind, a:st.base))
  elseif a:st.ahead > 0
    call add(parts, printf("%d ahead of %s", a:st.ahead, a:st.base))
  elseif a:st.behind > 0
    call add(parts, printf("%d behind %s", a:st.behind, a:st.base))
  endif
  return empty(parts) ? "up to date" : join(parts, ", ")
endfunction

" Nothing on offer: clean, on the mainline, level with origin.
function s:IsSynced(st)
  return empty(a:st.error) && a:st.files == 0 && a:st.ahead == 0
        \ && a:st.behind == 0 && a:st.branch == a:st.want
endfunction

" Everything we could do about a state, best first. Each one becomes its own
" entry under the repo, so a fix is picked off the list, not out of a menu.
function s:StateActions(st)
  let st = a:st
  if st.error == "not cloned"
    return []
  endif
  let actions = []
  if st.files > 0
    call add(actions, #{id: "stash", label: "stash the changes"})
  endif
  if st.behind > 0 && st.ahead == 0
    call add(actions, #{id: "ff", label: "fast-forward to " .. st.base})
  elseif st.behind > 0
    call add(actions, #{id: "rebase", label: "rebase onto " .. st.base})
  endif
  if st.ahead > 0
    call add(actions, #{id: "push", label: "push to origin/" .. st.branch})
    call add(actions, #{id: "log", label: "log what is unpushed"})
  endif
  if st.files > 0
    call add(actions, #{id: "discard", label: "discard the changes",
          \ confirm: printf("discard %s", s:Files(st.files))})
  endif
  if !empty(st.base)
    call add(actions, #{id: "reset", label: "reset --hard to " .. st.base,
          \ confirm: "reset --hard to " .. st.base})
  endif
  " Leaving a topic branch is rarely what you meant, so it comes last.
  if st.branch != st.want
    call add(actions, #{id: "checkout", label: "checkout " .. st.want, branch: st.want})
  endif
  call add(actions, #{id: "recheck", label: "recheck"})
  return actions
endfunction

function s:ConfirmDestructive(msg)
  return confirm(a:msg, "&Yes\n&No", 2, "Question") == 1
endfunction

" The list lives in a wipe-on-hide bottom window, so never edit over it.
function s:OpenRepo(repo)
  let here = win_getid()
  wincmd p
  if win_getid() == here
    exe "split " .. a:repo
  else
    exe "e " .. a:repo
  endif
endfunction

function s:RunAction(action, st)
  let st = a:st
  let id = a:action.id
  if id == "stash"
    " Staged first: fugitive runs git --literal-pathspecs, under which
    " `stash push -u` quietly leaves the untracked files behind.
    call git#ExecuteOrThrow([st.dir, "add", "-A"])
    call git#ExecuteOrThrow([st.dir, "stash", "push"])
    echo "Stashed, recover it with :G stash pop"
  elseif id == "discard"
    " A plain reset/clean stops at the gitlink, leaving the submodule dirty,
    " and single -f skips untracked dirs that are git repos of their own.
    call git#ExecuteOrThrow([st.dir, "reset", "--hard", "--recurse-submodules"])
    call git#ExecuteOrThrow([st.dir, "clean", "-ffd"])
    call git#ExecuteOrThrow([st.dir, "submodule", "foreach", "--recursive", "git", "clean", "-ffd"])
  elseif id == "checkout"
    " Land on it up to date, which is the only reason to go there.
    let branch = a:action.branch
    let fetched = FugitiveExecute([st.dir, "fetch", "origin", branch])['exit_status'] == 0
    call git#ExecuteOrThrow([st.dir, "checkout", branch])
    if fetched && FugitiveExecute([st.dir, "merge", "--ff-only", "origin/" .. branch])['exit_status'] != 0
      call init#Warn("%s has diverged from origin/%s", branch, branch)
    endif
    call git#UpdateSubmodule(st.dir)
  elseif id == "ff"
    call git#ExecuteOrThrow([st.dir, "merge", "--ff-only", st.base])
    call git#UpdateSubmodule(st.dir)
  elseif id == "rebase"
    call git#ExecuteOrThrow([st.dir, "rebase", st.base])
    call git#UpdateSubmodule(st.dir)
  elseif id == "push"
    call git#ExecuteOrThrow([st.dir, "push", "origin", st.branch])
  elseif id == "reset"
    call git#ExecuteOrThrow([st.dir, "reset", "--hard", st.base])
    call git#UpdateSubmodule(st.dir)
  elseif id == "log"
    call s:OpenRepo(st.repo)
    exe printf("G log %s..%s", st.base, st.branch)
  endif
endfunction

" One entry per thing to do: the repo's status, then a line per fix. A repo
" with nothing wrong is just the one line, and <CR> on any status opens it.
function s:RepoEntries(st, width)
  let entries = [#{st: a:st,
        \ line: printf("%-*s  %s", a:width, a:st.short, s:StatusText(a:st))}]
  if s:IsSynced(a:st)
    return entries
  endif
  for action in s:StateActions(a:st)
    call add(entries, #{st: a:st, action: action, line: "  " .. action.label})
  endfor
  return entries
endfunction

" An action changes what else is on offer, so redraw the repo's whole block.
function s:RefreshCheckBlock(winid, lnum, st)
  let nr = winbufnr(a:winid)
  let entries = getbufvar(nr, 'qutil_line_data', [])
  let first = a:lnum - 1
  while first > 0 && entries[first - 1].st.repo == a:st.repo
    let first -= 1
  endwhile
  let last = a:lnum - 1
  while last + 1 < len(entries) && entries[last + 1].st.repo == a:st.repo
    let last += 1
  endwhile

  let width = getbufvar(nr, 'check_width', len(a:st.short))
  let fresh = s:RepoEntries(s:GetRepoState(a:st.repo, a:st.want), width)
  " Append before deleting: emptying the buffer would leave a blank line.
  call appendbufline(nr, last + 1, map(copy(fresh), 'v:val.line'))
  call deletebufline(nr, first + 1, last + 1)
  let head = first > 0 ? entries[0 : first - 1] : []
  call qutil#SetLineData(nr, head + fresh + entries[last + 1 :])
  call win_execute(a:winid, printf("call cursor(%d, 1)", first + 1))
endfunction

function s:OnCheckLine()
  let entry = qutil#GetLineData()
  if !has_key(entry, 'action')
    return s:OpenRepo(entry.st.repo)
  endif
  " Destructive fixes arm on the first <CR> and run on the second, so the
  " confirmation stays on the line you are already aiming at.
  let armed = entry.st.repo .. " " .. entry.action.id
  if has_key(entry.action, 'confirm') && get(b:, 'check_armed', '') != armed
    let b:check_armed = armed
    return init#Warn("%s: <CR> again to %s", entry.st.short, entry.action.confirm)
  endif
  unlet! b:check_armed
  let winid = win_getid()
  let lnum = line('.')
  try
    call s:RunAction(entry.action, entry.st)
  catch
    call init#Warn("%s: %s", entry.st.short, v:exception)
  endtry
  call s:RefreshCheckBlock(winid, lnum, entry.st)
endfunction

" TODO: :Unmerged is the last caller left, and it still force-updates in one
" blunt step. Probably wants the same treatment as :Check: derive the state
" first, then offer the fixes as entries instead of picking one for you.
function! s:ForceUpdateRepo(repo, ...)
  let repo = FugitiveExtractGitDir(a:repo)
  if !git#IsClean(repo) &&
        \ !s:ConfirmDestructive("Throw away local changes in " .. fnamemodify(a:repo, ':t') .. "?")
    return
  endif
  if a:0 > 0
    let branch = a:1
    call git#ExecuteOrThrow([repo, "reset", "--hard"])
    call git#ExecuteOrThrow([repo, "checkout", branch])
  else
    let branch = git#GetBranch(a:repo)
    if empty(branch)
      echo "Detached HEAD!"
      return
    endif
  endif

  let dict = FugitiveExecute([repo, "fetch", "origin", branch])
  if dict['exit_status'] == 0
    call git#ExecuteOrThrow([repo, "reset", "--hard", "origin/" .. branch])
  else
    call git#ExecuteOrThrow([repo, "reset", "--hard", branch])
  endif

  call git#UpdateSubmodule(repo)

  if !git#IsClean(repo)
    exe "split " .. a:repo
    let w = win_getid()
    G
    call win_execute(w, 'close')
    echo "Untracked files."
  else
    echo printf("%s is clean and up to date!", branch)
  endif
endfunction

" :Check takes a repo by its directory name, no argument checks all of them.
function s:CheckTargets(pat)
  let targets = map(s:GetTargets(), '[v:val[0], v:val[1]]')
  call add(targets, [get(g:, "AIDISTRO", expand("~/aidistro")), "master"])
  if empty(a:pat)
    return targets
  endif
  return filter(targets, 'stridx(fnamemodify(v:val[0], ":t"), a:pat) >= 0')
endfunction

" No argument means the repo we are sitting in, if that is one at all.
function s:CurrentTarget()
  let worktree = FugitiveWorkTree()
  if empty(worktree)
    return []
  endif
  let dir = FugitiveExtractGitDir(worktree)
  for [repo, want] in s:CheckTargets("")
    if FugitiveExtractGitDir(repo) == dir
      return [[repo, want]]
    endif
  endfor
  " Not one of ours, so it has no mainline to hold it to.
  return [[worktree, git#GetBranch(dir)]]
endfunction

function! s:ShowRepoStatus(bang, pat)
  let targets = empty(a:bang) && empty(a:pat) ? s:CurrentTarget() : []
  if empty(targets)
    let targets = s:CheckTargets(a:pat)
  endif
  if empty(targets)
    return init#Warn("No repo matches '%s'", a:pat)
  endif

  let states = []
  for [repo, branch] in targets
    echo printf("Checking %s...", fnamemodify(repo, ':t'))
    redraw
    try
      call add(states, s:GetRepoState(repo, branch))
    catch
      " One unreachable remote must not cost us the whole list.
      let st = s:NewRepoState(repo, branch)
      let st.error = v:exception
      call add(states, st)
    endtry
  endfor

  let width = max(map(copy(states), 'len(v:val.short)'))
  let entries = []
  for st in states
    call extend(entries, s:RepoEntries(st, width))
  endfor
  let lines = map(copy(entries), 'v:val.line')
  let nr = qutil#CreateCustomQuickfix(lines, "Check", function("s:OnCheckLine"))
  if nr < 0
    return
  endif
  call qutil#SetLineData(nr, entries)
  call setbufvar(nr, 'check_width', width)
endfunction

command! -bang -nargs=? -complete=customlist,CheckCompl Check call s:ShowRepoStatus("<bang>", <q-args>)

function! CheckCompl(ArgLead, CmdLine, CursorPos)
  if a:CursorPos < len(a:CmdLine)
    return []
  endif
  let repos = map(s:CheckTargets(""), 'fnamemodify(v:val[0], ":t")')
  " Prefixes first, then whatever merely contains the lead.
  let prefix = filter(copy(repos), 'stridx(v:val, a:ArgLead) == 0')
  return prefix + filter(repos, 'stridx(v:val, a:ArgLead) > 0')
endfunction
"}}}

""""""""""""""""""""""""""""Mender"""""""""""""""""""""""""" {{{
""""""""""""""""""""""""""""""""""""""""""""""""""""""""""""
function s:DetermineImage()
  let artifact = init#SystemOrThrow(["ssh", g:HOST, "mender show-artifact"])
  let commitish = matchstr(artifact[0],  '-g\([0-9a-f]\+\)')[2:]
  if empty(commitish)
    echo "Operation failed."
    return init#CustomBottomBuffer('Mender output', artifact)
  endif
  exe "Repo " .. fnamemodify(g:AIDISTRO, ':t')
  let aidistro_commitish = git#HashOrThrow("HEAD")
  let len = min([len(aidistro_commitish), len(commitish)])
  if aidistro_commitish[:len-1] != commitish[:len-1]
    call init#Warn(printf("Commit differs from %s!", g:AIDISTRO))
  else
    echo "Commit matched with " .. g:AIDISTRO
  endif
  exe printf("G log %s -n 1", commitish)
  silent only
endfunction

command -nargs=0 Mender call s:DetermineImage()

function s:DetermineRsyncDir()
  let cmd = "df -h --output=fstype,avail,target | tail +2 | sort -r -h -k2"
  call init#OnJobOutput(["ssh", g:HOST, cmd], 'work#OnDiskFree')
endfunction

function work#OnDiskFree(fs)
  let fs = filter(a:fs, '!empty(v:val)')
  if empty(fs)
    return init#Warn("Will not update RSYNC directory! No mounts detected!")
  endif
  const blacklist_fs = "nfs"
  call filter(fs, 'stridx(split(v:val)[0], blacklist_fs) < 0')
  " Try to auto-detecting
  const target = "/dev/shm"
  let res = filter(copy(fs), 'stridx(v:val, target) >= 0')
  if len(res) > 0
    call assert_true(len(res) == 0)
    return work#OnFilesystem(res[0])
  endif
  call qutil#CreateOneShotQuickfix(fs, "Choose RSYNC directory", "work#OnFilesystem")
endfunction

function work#OnFilesystem(entry)
  let [source, avail, target] = split(a:entry)
  let g:RSYNC_DIR = target
  call s:FlushShada()
  if stridx(avail, "G") < 0
    call init#Warn("Have %s available in %s", avail, g:RSYNC_DIR)
  endif
endfunction

" The flag lives in u-boot's env, not in a file. fw_printenv exits 0 even for an
" unset variable, so match the value instead of trusting its status.
function s:EnsureMenderCommit()
  const pending = "fw_printenv upgrade_available | grep -qx upgrade_available=1"
  call init#OnJobExit(["ssh", g:HOST, pending], 'work#OnCheckUpdate')
endfunction

function work#OnCheckUpdate(code)
  if a:code != 0
    return
  endif
  echo "Committing mender update..."
  call init#OnJobSuccess(["ssh", g:HOST, "mender commit"], 'work#OnMenderCommitted')
endfunction

function work#OnMenderCommitted()
  echo "Committed the mender update."
endfunction
"}}}

""""""""""""""""""""""""""""Gitlab"""""""""""""""""""""""""" {{{
""""""""""""""""""""""""""""""""""""""""""""""""""""""""""""

let g:gitlab_token_file = stdpath('state') .. "/gitlab_token.txt"
if filereadable(g:gitlab_token_file)
  let g:gitlab_token = readfile(g:gitlab_token_file)[0]
  let today = strftime('%Y-%m-%d')
  if today ># '2027-08-03'
    call init#Warn("Your gitlab token has expired!")
  endif
else
  call init#Warn("No gitlab token set up!")
  let g:gitlab_token = ""
endif

function! work#OnGitlabResponse(req, cb)
  let cmd = ["curl", "--silent", "--header", "PRIVATE-TOKEN:" .. g:gitlab_token, a:req]
  return init#OnJobOutput(cmd, function("s:DecodeJsonResponse", [a:cb]))
endfunction

function! s:DecodeJsonResponse(cb, output)
  call assert_true(len(a:output) <= 1)
  if len(a:output) >= 1
    " Anything but json means the request never reached what it was after: an
    " expired token answers with a login page. Nothing to hand over.
    try
      let dict = empty(a:output[0]) ? #{} : json_decode(a:output[0])
    catch
      return
    endtry
    " Gitlab answers its list endpoints with a json array.
    if type(dict) != v:t_dict && type(dict) != v:t_list
      return
    endif
    call function(a:cb)(dict)
  endif
endfunction

function! work#GitlabModify(method, req)
  let cmd = ["curl", "--silent", "--show-error", "--fail-with-body", "--request", a:method,
        \ "--header", "PRIVATE-TOKEN:" .. g:gitlab_token, a:req]
  return init#SystemOrThrow(cmd)
endfunction

" Fields go through --data-urlencode: note bodies are markdown, so they carry
" newlines and backticks that have no business in a query string.
function! work#GitlabPost(req, fields)
  let cmd = ["curl", "--silent", "--show-error", "--fail-with-body", "--request", "POST",
        \ "--header", "PRIVATE-TOKEN:" .. g:gitlab_token]
  for field in a:fields
    let cmd += ["--data-urlencode", field]
  endfor
  return init#SystemOrThrow(cmd + [a:req])
endfunction

function! work#GitlabRequest(req)
  let cmd = ["curl", "--silent", "--header", "PRIVATE-TOKEN:" .. g:gitlab_token, a:req]
  return init#SystemOrThrow(cmd)
endfunction

function! work#OnGitlabUser(cb)
  if !exists('g:gitlab_user')
    call work#OnGitlabResponse("https://gitlab.com/api/v4/user", function("s:OnGitlabUser", [a:cb]))
  else
    call function(a:cb)()
  endif
endfunction

function! s:OnGitlabUser(cb, user)
  let g:gitlab_user = a:user["id"]
  call function(a:cb)()
endfunction

function! work#OpenMergeRequstQuickfix(bang)
  call work#OnGitlabUser(function("s:OnMyMergeRequests", [a:bang]))
endfunction

function! s:OnMyMergeRequests(bang)
  let field = empty(a:bang) ? "author_id" : "assignee_id"
  let req = printf("https://gitlab.com/api/v4/merge_requests?scope=all&%s=%s&state=opened&per_page=100", field, g:gitlab_user)
  call work#OnGitlabResponse(req, function("s:OnMergeRequestDict", [req]))
endfunction

function s:CompareTimestamps(lhs, rhs)
  if a:lhs.timestamp < a:rhs.timestamp
    return -1
  elseif a:lhs.timestamp > a:rhs.timestamp
    return 1
  else
    return 0
  endif
endfunction

function! s:OnMergeRequestDict(req, dict)
  const only_other_reviews = stridx(a:req, "author_id") < 0
  let list = []
  for entry in a:dict
    if only_other_reviews && entry["author"]["id"] == g:gitlab_user
      continue
    endif
    let repo = matchstr(entry["web_url"], '/\zs[^/]\+\ze/-/merge_requests')
    let targets = filter(s:GetTargets(), "stridx(v:val[0], repo) >= 0")
    let item = #{
          \ title: entry["title"],
          \ repo_id: entry["project_id"],
          \ mr_id: entry["iid"],
          \ timestamp: entry["created_at"],
          \ repo: repo,
          \ url: entry["web_url"],
          \ branch: entry["source_branch"],
          \ target_branch: entry["target_branch"]
          \ }
    if len(targets) >= 1
      let item["repo_full"] = targets[0][0]
    endif
    call add(list, item)
  endfor

  call sort(list, function("s:CompareTimestamps"))
  let lines = map(copy(list), "printf('[%s] %s', v:val.repo, v:val.title)")
  let nr = qutil#CreateCustomQuickfix(lines, "Gitlab", function("s:ShowMergeRequestHelp"))
  call qutil#SetLineData(nr, list)
  nnoremap <silent> <buffer> T :call <SID>WorktreeMergeRequest()<CR>
  nnoremap <silent> <buffer> n :call <SID>ShowNotesMergeRequest()<CR>
  nnoremap <silent> <buffer> b :call <SID>GetBranchMergeRequest()<CR>
  nnoremap <silent> <buffer> w :call <SID>GetMergeRequestURL()<CR>
endfunction

function s:ShowMergeRequestHelp()
  echo "(T) Edit in worktree (n) Show notes (b) Copy branch (w) Open URL"
endfunction

function! s:GetMergeRequestURL()
  let entry = qutil#GetLineData()
  call init#ToClipboard(entry["url"])
  " quit
endfunction

" Only the repos in s:GetTargets() come with a path to clone from.
function! s:MergeRequestRepo(entry)
  if !has_key(a:entry, "repo_full")
    call init#Warn("Unknown repo %s, add it to s:GetTargets()!", a:entry["repo"])
    return ''
  endif
  if empty(FugitiveExtractGitDir(a:entry["repo_full"]))
    call init#Warn("Not a git repo: %s", a:entry["repo_full"])
    return ''
  endif
  return a:entry["repo_full"]
endfunction

function! s:GetBranchMergeRequest()
  let entry = qutil#GetLineData()
  call init#ToClipboard(entry["branch"])
endfunction

function! s:ShowNotesMergeRequest()
  let entry = qutil#GetLineData()
  let repo = s:MergeRequestRepo(entry)
  if empty(repo)
    return
  endif
  call s:RequestGitlabNotes(#{repo: repo, branch: entry["branch"],
        \ url: entry["url"],
        \ base: printf("https://gitlab.com/api/v4/projects/%s/merge_requests/%s",
        \              entry["repo_id"], entry["mr_id"])})
endfunction

" Also the way the list refreshes itself after resolving a thread.
function! s:RequestGitlabNotes(mr)
  call work#OnGitlabResponse(a:mr.base .. "/discussions?per_page=100",
        \ function("s:ShowGitlabNotes", [a:mr]))
endfunction

function! s:WorktreeMergeRequest()
  let entry = qutil#GetLineData()
  let repo = s:MergeRequestRepo(entry)
  if empty(repo)
    return
  endif
  let branch = entry["branch"]
  let target_branch = entry["target_branch"]
  " Git refuses it too, but only after the fetch and with a vaguer message
  if git#GetBranch(repo) ==# branch
    return init#Warn("%s is checked out in %s, switch away from it first", branch, repo)
  endif

  let git_dir = FugitiveExtractGitDir(repo)
  call git#CloseWorktree(repo)
  call git#ExecuteOrThrow([git_dir, "fetch", "origin", branch])

  call git#TrackBranch("!", branch, git_dir)
  call git#OpenWorktree(branch, repo, #{preview: 1, on_success: function("s:OnMergeRequestWorktree", [repo, target_branch])})
endfunction

function! s:OnMergeRequestWorktree(repo, target_branch)
  const path = git#WorktreePath(a:repo)
  exe "e " .. path
  only
  call init#SystemOrThrow(["git", "fetch", "origin", a:target_branch])
  exe "R origin/" .. a:target_branch
endfunction

" A fugitive object for a commit that is not in the local clone opens as an
" empty buffer instead of failing, so make sure the commit is there first. The
" merge request branch is fetched at most once per invocation.
function! s:EnsureCommit(ctx, sha)
  if has_key(a:ctx.checked, a:sha)
    return a:ctx.checked[a:sha]
  endif

  let args = [a:ctx.git_dir, "cat-file", "-e", a:sha .. "^{commit}"]
  let ok = FugitiveExecute(args)["exit_status"] == 0
  if !ok && !a:ctx.fetched
    let a:ctx.fetched = v:true
    call git#ExecuteOrThrow([a:ctx.git_dir, "fetch", "origin", a:ctx.branch],
          \ printf("Failed to fetch %s!", a:ctx.branch))
    let ok = FugitiveExecute(args)["exit_status"] == 0
  endif

  let a:ctx.checked[a:sha] = ok
  return ok
endfunction

" Resolve a note position to a [filename, lnum] pair. Comments on deleted lines
" have a null new_line, so fall back to the old side of the diff.
function! s:GitlabNotePosition(ctx, pos)
  let new_line = get(a:pos, "new_line", v:null)
  if new_line isnot v:null
    let path = a:pos["new_path"]
    let sha = get(a:pos, "head_sha", a:ctx.head)
    let line = new_line
  else
    let path = get(a:pos, "old_path", get(a:pos, "new_path", ""))
    let sha = get(a:pos, "base_sha", get(a:pos, "start_sha", a:ctx.head))
    let old_line = get(a:pos, "old_line", v:null)
    let line = old_line is v:null ? 0 : old_line
  endif

  let file = printf("%s/%s", a:ctx.repo, path)
  if sha == a:ctx.head
    return [file, line]
  endif
  if !s:EnsureCommit(a:ctx, sha)
    " Better a stale worktree line than a blank fugitive buffer.
    let a:ctx.missing += 1
    return [file, line]
  endif
  return [FugitiveFind(printf("%s:%s", sha, file)), line]
endfunction

" Order threads by their location in the diff, oldest first within a file.
function s:CompareThreads(lhs, rhs)
  if a:lhs.path != a:rhs.path
    return a:lhs.path < a:rhs.path ? -1 : 1
  endif
  if a:lhs.lnum != a:rhs.lnum
    return a:lhs.lnum < a:rhs.lnum ? -1 : 1
  endif
  return s:CompareTimestamps(a:lhs, a:rhs)
endfunction

function! s:ShowGitlabNotes(mr, resp)
  if type(a:resp) != v:t_list
    return init#Warn("Unexpected gitlab response for discussions!")
  endif

  let head = git#HashOrThrow("HEAD", a:mr.repo)
  let ctx = #{repo: a:mr.repo, branch: a:mr.branch, head: head,
        \ git_dir: FugitiveExtractGitDir(a:mr.repo),
        \ checked: #{}, fetched: v:false, missing: 0}
  let threads = []
  for discussion in a:resp
    " A discussion *is* the thread, and it carries its own resolved state.
    if !get(discussion, "resolvable", v:false) || get(discussion, "resolved", v:true)
      continue
    endif

    " The position lives on the note that opened the thread; replies inherit it.
    let pos = #{}
    for note in get(discussion, "notes", [])
      let pos = get(note, "position", #{})
      if !empty(pos)
        break
      endif
    endfor
    if empty(pos)
      continue
    endif

    " Notes arrive oldest first, which is the order to read a thread in.
    let notes = filter(copy(discussion["notes"]), '!get(v:val, "system", v:false)')
    if empty(notes)
      continue
    endif

    let [url, line] = s:GitlabNotePosition(ctx, pos)
    call add(threads, #{url: url, lnum: line, notes: notes, id: discussion["id"],
          \ path: get(pos, "new_path", get(pos, "old_path", "")),
          \ timestamp: notes[0]["created_at"]})
  endfor

  " Walk the diff top to bottom, one whole thread at a time.
  call sort(threads, function("s:CompareThreads"))

  " One line per thread: <CR> opens the conversation without leaving the list.
  let width = 0
  for thread in threads
    let thread.where = printf("%s:%d", thread.path, thread.lnum)
    let width = max([width, len(thread.where)])
  endfor

  let lines = []
  for thread in threads
    let opener = thread.notes[0]
    let count = len(thread.notes) > 1 ? printf(" +%d", len(thread.notes) - 1) : "   "
    call add(lines, [
          \ [printf("%-*S", width, thread.where), "Directory"],
          \ [count, "Number"],
          \ [printf("  %s: ", opener["author"]["username"]), "Identifier"],
          \ [s:FlattenBody(opener["body"]), "Normal"]])
  endfor

  let nr = qutil#CreateCustomQuickfix(lines, "Notes", function("s:ShowGitlabThread"))
  if nr <= 0
    return
  endif
  call qutil#SetLineData(nr, threads)
  call qutil#AllowStep(nr)
  call setbufvar(nr, "gitlab_mr", a:mr)
  nnoremap <silent> <buffer> R :call <SID>ResolveGitlabThread()<CR>
  nnoremap <silent> <buffer> r :call <SID>ReplyGitlabThread()<CR>
  nnoremap <silent> <buffer> w :call <SID>GetGitlabNoteURL()<CR>
  if ctx.missing > 0
    call init#Warn(printf("%d note(s) point at commits missing from %s!", ctx.missing, a:mr.branch))
  endif
endfunction

" The #note_<id> anchor on the merge request page opens the thread in place,
" which is where you can reply to it.
function! s:GetGitlabNoteURL()
  let thread = qutil#GetLineData()
  call init#ToClipboard(printf("%s#note_%s", b:gitlab_mr.url, thread.notes[0]["id"]))
endfunction

function! s:ResolveGitlabThread()
  let thread = qutil#GetLineData()
  let mr = b:gitlab_mr
  call work#GitlabModify("PUT", printf("%s/discussions/%s?resolved=true", mr.base, thread.id))
  echo "Resolved " .. thread.where
  " Refetch so the list matches gitlab again.
  call s:RequestGitlabNotes(mr)
endfunction

" Compose the reply right under the thread it answers. :w posts it, :q! throws it
" away. Replying never resolves: that stays R's job.
function! s:ReplyGitlabThread()
  let thread = qutil#GetLineData()
  let mr = b:gitlab_mr

  botright new
  let compose = win_getid()

  above new
  let lines = s:ThreadLines(thread, winwidth(0) - 2)
  let nr = nvim_create_buf(v:false, v:true)
  call nvim_buf_set_lines(nr, 0, -1, v:true, lines)
  call setbufvar(nr, "&bufhidden", "wipe")
  call setbufvar(nr, "&filetype", "markdown")
  call setbufvar(nr, "&modifiable", v:false)
  exe "buffer " .. nr
  exe "resize " .. min([len(lines), 10])
  setlocal winfixheight
  let preview = win_getid()

  " Last resize wins the rows, so size the compose window after the preview.
  call win_gotoid(compose)
  resize 10
  call init#BufInput("gitlab-reply://" .. thread.where,
        \ #{filetype: 'markdown', tied: [preview],
        \ msg: "Reply not posted; :w posts it, :q! drops it"},
        \ expand("<SID>") .. "SendGitlabReply")
  let b:gitlab_mr = mr
  let b:gitlab_thread = thread
endfunction

function! s:SendGitlabReply()
  let body = trim(join(getline(1, "$"), "\n"))
  if empty(body)
    " Still modified, so :w posts once there is something to post.
    return init#Warn("Nothing to reply with!")
  endif

  let mr = b:gitlab_mr
  let thread = b:gitlab_thread
  " A throw here leaves the text and both windows alone for another :w.
  call work#GitlabPost(printf("%s/discussions/%s/notes", mr.base, thread.id),
        \ ["body=" .. body])
  setlocal nomodified
  " The preview is tied to this buffer, so closing here takes it along.
  close
  echo "Replied to " .. thread.where
  " Refetch so the reply count in the list matches gitlab again.
  call s:RequestGitlabNotes(mr)
endfunction

" Note bodies are markdown and routinely span several lines.
function! s:FlattenBody(body)
  return trim(substitute(a:body, '\_s\+', ' ', 'g'))
endfunction

function! s:WrapBody(text, width)
  let lines = []
  let rest = a:text
  while len(rest) > a:width
    let cut = strridx(rest[: a:width], " ")
    let cut = cut <= 0 ? a:width : cut
    call add(lines, rest[: cut - 1])
    let rest = trim(rest[cut :])
  endwhile
  if !empty(rest) || empty(lines)
    call add(lines, rest)
  endif
  return lines
endfunction

" Bodies are markdown, so they keep their own line breaks and the filetype does
" the highlighting. Headers are markdown too: extmarks would win over syntax.
function! s:ThreadLines(thread, width)
  let lines = []
  for note in a:thread.notes
    if !empty(lines)
      call add(lines, "")
    endif
    let when = substitute(note["created_at"], 'T\(\d\+:\d\+\).*', ' \1 UTC', "")
    call add(lines, printf("### %s %s", note["author"]["username"], when))
    for line in split(substitute(note["body"], "\r", "", "g"), "\n")
      call extend(lines, s:WrapBody(line, a:width))
    endfor
  endfor
  return lines
endfunction

" Jump to the commented line like a quickfix entry, then float the thread at
" the cursor. The cursor lands on the line, not in the float.
function! s:ShowGitlabThread()
  let thread = qutil#GetLineData()

  wincmd p
  if qutil#IsQuickfix()
    " Nothing to jump in: the list is the only window.
    above new
  endif
  exe "edit " .. fnameescape(thread.url)
  call cursor(thread.lnum, 1)
  normal! zz
  " 'relative: cursor' below resolves against the last redraw, which would
  " still put the float where the cursor was before this jump.
  redraw

  let width = min([100, &columns - 4])
  let lines = s:ThreadLines(thread, width - 2)

  let nr = nvim_create_buf(v:false, v:true)
  call setbufvar(nr, "&bufhidden", "wipe")
  call nvim_buf_set_lines(nr, 0, -1, v:true, lines)
  call setbufvar(nr, "&filetype", "markdown")
  call setbufvar(nr, "&modifiable", v:false)

  let win = nvim_open_win(nr, v:false, #{relative: "cursor", row: 1, col: 0, anchor: "NW",
        \ width: width, height: min([len(lines), &lines / 2]),
        \ style: "minimal", border: "rounded", title: thread.where})
  call setwinvar(win, "&winhighlight", "NormalFloat:Normal")
  " Dismiss it on the next move or when leaving, like an LSP hover. Cleared on
  " every open so only the current float is ever registered.
  augroup GitlabThreadFloat
    autocmd!
    " The jump above fires its own CursorMoved once this function returns, so
    " moves that are still on the line have to be ignored.
    exe printf("autocmd CursorMoved <buffer> call s:CloseThreadFloat(%d, %d)", win, thread.lnum)
    exe printf("autocmd BufLeave,WinLeave <buffer> call s:CloseThreadFloat(%d, 0)", win)
  augroup END
endfunction

function! s:CloseThreadFloat(win, keep_lnum)
  if line('.') == a:keep_lnum
    return
  endif
  autocmd! GitlabThreadFloat
  if nvim_win_is_valid(a:win)
    call nvim_win_close(a:win, v:true)
  endif
endfunction

function! s:MrCommand(bang, arg)
  if !empty(a:arg)
    if empty(a:bang)
      call work#OpenMergeRequest(a:arg)
    else
      return init#Warn("Bang is not allowed in this context!")
    endif
  else
    call work#OpenMergeRequstQuickfix(a:bang)
  endif
endfunction

command! -nargs=? -bang -complete=customlist,qutil#ReposCompl Mr call s:MrCommand("<bang>", <q-args>)
cabbr MR Mr

function! s:CollectEveryUnmergedMr(repo)
  let req = printf("https://gitlab.com/api/v4/merge_requests?assignee_id=%s&state=all&&per_page=100", g:gitlab_user)
  call work#OnGitlabResponse(req, function("s:OnEveryUnmergedMr", [a:repo]))
endfunction

" An empty repo walks every target that has a merge request; a repo scopes the
" walk to it, so branches in a repo without a single merge request show up too.
function! s:OnEveryUnmergedMr(repo, dict)
  let repo_to_branch = #{}
  for entry in a:dict
    let repo = matchstr(entry["web_url"], '/\zs[^/]\+\ze/-/merge_requests')
    let targets = filter(s:GetTargets(), "stridx(v:val[0], repo) >= 0")
    if len(targets) >= 1
      let repo = targets[0][0]
      let branch = entry["source_branch"]
      if branch == "obsidian-master"
        throw string(entry)
      endif
      if !has_key(repo_to_branch, repo)
        let repo_to_branch[repo] = #{}
      endif
      let repo_to_branch[repo][branch] = 1
    endif
  endfor
  let list = []
  let current_author = git#ExecuteOrThrow(["config", "user.name"])[0]
  for repo in empty(a:repo) ? keys(repo_to_branch) : [a:repo]
    let git_dir = FugitiveExtractGitDir(repo)
    if empty(git_dir)
      " A target that isn't cloned locally has no branches to report on.
      if !empty(a:repo)
        return init#Warn("%s is not a git repository!", repo)
      endif
      continue
    endif
    let cmd = [git_dir, "for-each-ref", "--sort=-committerdate", "refs/heads/", "--format=%(refname:short)"]
    let local_branches = git#ExecuteOrThrow(cmd)
    let remote_branches = get(repo_to_branch, repo, #{})
    for branch in local_branches
      let targets = filter(s:GetTargets(), "stridx(v:val[0], repo) >= 0")
      let master_branch = len(targets) >= 1 ? targets[0][1] : ""
      if !has_key(remote_branches, branch) && branch != master_branch
        let author = git#ExecuteOrThrow([git_dir, "log", branch, "-1", "--pretty=%an"])[0]
        if author == current_author
          call add(list, #{repo: repo, branch: branch, main: master_branch})
        endif
      endif
    endfor
  endfor
  " Scoped to one repo every line carries the same prefix, so leave it out.
  let lines = map(copy(list), empty(a:repo)
        \ ? "printf('%s: %s', v:val.repo, v:val.branch)" : "v:val.branch")
  let nr = qutil#CreateCustomQuickfix(lines, "Unmerged", function("s:OnUnmergedBranch"))
  if nr > 0
    call qutil#SetLineData(nr, list)
    call qutil#AllowStep(nr)
  endif
endfunction

" What the branch carries: its commits over the mainline, in a fugitive log.
" The log lands next to the list and the cursor goes back to it, so the next
" branch is one press away.
function! s:OnUnmergedBranch()
  let entry = qutil#GetLineData()
  call s:OpenRepo(entry.repo)

  let main = empty(entry.main) ? git#GetMasterOrThrow(v:false) : entry.main
  let commits = git#BranchCommitsOrThrow(entry.branch, main)
  if empty(commits)
    echo printf("%s has no commits over %s!", entry.branch, main)
  else
    " '++curwin' keeps the log in the window OpenRepo just used: fugitive
    " splits a second one otherwise, over the list.
    exe printf("G ++curwin log -n %d %s", len(commits), commits[0])
  endif
endfunction

" The repo being edited, unless a bang asks for every target at once.
function! s:UnmergedCommand(bang, arg)
  if !empty(a:arg)
    let repo = substitute(fnamemodify(a:arg, ":p"), '/\+$', "", "")
  elseif !empty(a:bang)
    let repo = ""
  else
    let repo = FugitiveWorkTree()
    if empty(repo)
      return init#Warn("Not in a git repository!")
    endif
  endif
  call work#OnGitlabUser(function("s:CollectEveryUnmergedMr", [repo]))
endfunction

command! -nargs=? -bang -complete=customlist,qutil#ReposCompl Unmerged
      \ call s:UnmergedCommand("<bang>", <q-args>)

function! s:CollectEveryMergedMr()
  let req = printf("https://gitlab.com/api/v4/merge_requests?assignee_id=%s&state=merged&&per_page=100", g:gitlab_user)
  call work#OnGitlabResponse(req, function("s:OnEveryMergedMr"))
endfunction

function! s:OnEveryMergedMr(dict)
  let items = []
  for entry in a:dict
    let repo = matchstr(entry["web_url"], '/\zs[^/]\+\ze/-/merge_requests')
    let title = entry["title"]
    let branch = entry["source_branch"]
    let timestamp = entry["merged_at"]
    let issue = work#ExtractIssue(branch)
    if empty(issue)
      let issue = work#ExtractIssue(title)
    endif
    call add(items, #{repo: repo, title: title, issue: issue, timestamp: timestamp})
  endfor
  call sort(items, function("s:CompareTimestamps"))
  call reverse(items)
  let issues = map(copy(items), "v:val.issue")
  let items = map(items, "printf('%s: %s', v:val.repo, v:val.title)")
  let nr = qutil#CreateCustomQuickfix(items, "Merged", function("s:OnMergedBranch"))
  call qutil#SetLineData(nr, issues)
endfunction

function! s:OnMergedBranch()
  let issue = qutil#GetLineData()
  if !empty(issue)
    call work#OpenJira(issue)
  else
    echo "Unknown issue!"
  endif
endfunction

command! -nargs=0 Merged call work#OnGitlabUser(function("s:CollectEveryMergedMr"))

"}}}

""""""""""""""""""""""""""""Jenkins"""""""""""""""""""""""""" {{{
"""""""""""""""""""""""""""""""""""""""""""""""""""""""""""""

let g:alcatraz_ai_user = "stefan@alcatraz.ai"
let g:jenkins_token_file = stdpath('state') .. "/jenkins_token.txt"
if filereadable(g:jenkins_token_file)
  let g:jenkins_token = readfile(g:jenkins_token_file)[0]
else
  call init#Warn("No jenkins token set up!")
  let g:jenkins_token = ""
endif

" Argv, never a shell string: the token would show up in the process list.
function! s:JenkinsCurl(req)
  let credentials = printf("%s:%s", g:alcatraz_ai_user, g:jenkins_token)
  return ["curl", "--silent", "--globoff", "-u", credentials, a:req]
endfunction

function! work#OnJenkinsResponse(req, cb)
  return init#OnJobOutput(s:JenkinsCurl(a:req), function("s:DecodeJsonResponse", [a:cb]))
endfunction

let s:jenkins_jobs = ["aidistro_p1", "aidistro_obsidian", "aidistro_obsidian_release"]

function s:BuildsRequest(job)
  return printf(
        \ "https://jenkins.alcatraz.ai/job/%s/api/json?tree=builds[number,result,timestamp,duration,building,url,"
        \ .. "actions[causes[userId],parameters[name,value],lastBuiltRevision[branch[name]]]]{,100}",
        \ a:job)
endfunction

function s:ShowBuilds()
  let ns = "jenkins_builds"
  for job in s:jenkins_jobs
    let Cb = init#JoinCallbacks(ns, job, function("s:OnBuildsResponse"), len(s:jenkins_jobs))
    call work#OnJenkinsResponse(s:BuildsRequest(job), Cb)
  endfor
endfunction

function! s:FindUserId(json)
  if type(a:json) == v:t_list
    for item in a:json
      let user_id = s:FindUserId(item)
      if !empty(user_id)
        return user_id
      endif
    endfor
  elseif type(a:json) == v:t_dict
    if has_key(a:json, "userId")
      return a:json["userId"]
    endif
    for v in values(a:json)
      let t = type(v)
      if t == v:t_list || t == v:t_dict
        let user_id = s:FindUserId(v)
        if !empty(user_id)
          return user_id
        endif
      endif
    endfor
  endif
  return ""
endfunction

" What was checked out, not what was asked for: the release job leaves its branch
" parameter unexpanded, so that one is only good as a fallback.
function! s:FindBranch(build)
  for action in a:build["actions"]
    let branch = init#Get(action, "lastBuiltRevision", "branch", 0, "name", "")
    if !empty(branch)
      return substitute(branch, '^\%(refs/remotes/\)\?origin/', "", "")
    endif
  endfor
  for action in a:build["actions"]
    for param in get(action, "parameters", [])
      if param["name"] == "branch" && param["value"] !~# '^\${'
        return param["value"]
      endif
    endfor
  endfor
  return ""
endfunction

function! s:OnBuildsResponse(response_list)
  let items = []
  for [job, json] in a:response_list
    " A jenkins that is down answers with nothing, hence the default.
    for build in get(json, "builds", [])
      let user = s:FindUserId(build)
      if user != g:alcatraz_ai_user
        continue
      endif
      let timestamp = build["timestamp"] / 1000
      " A running build has no result yet, so the flag names its state.
      let status = build["building"] ? "BUILDING" : build["result"]
      call add(items, #{job: job, number: build["number"], status: status,
            \ branch: s:FindBranch(build), timestamp: timestamp,
            \ when: init#PrettyDate(timestamp), url: build["url"]})
    endfor
  endfor
  call sort(items, function("s:CompareTimestamps"))
  call reverse(items)
  " Columns are not worth padding: the quickfix leaves the entry names ragged, so
  " nothing after them lines up anyway.
  let entries = map(copy(items), '#{key: printf("%s/%s", v:val.job, v:val.number), data: v:val,
        \ text: printf("[%s]%s: %s", v:val.status,
        \              empty(v:val.branch) ? "" : " " .. v:val.branch, v:val.when)}')
  call qutil#SetLazyQuickfix(entries, "Builds", "jenkins", function("s:RenderBuild"))
endfunction

" The whole console log: a couple of megabytes an image build, which is a second
" over the wire, and asking for only its tail costs about as much.
function! s:RenderBuild(name, build)
  let log = systemlist(s:JenkinsCurl(a:build.url .. "consoleText"))
  if v:shell_error
    let log = ["Could not fetch the log:"] + log
  endif
  return [printf("# %s %s (%s) [%s]: %s", a:build.job, a:build.number, a:build.branch,
        \ a:build.status, a:build.when), a:build.url, ""] + log
endfunction

command! -nargs=0 -bang Builds if <bang>0 | call s:CopyBuildUrl() | else | call s:ShowBuilds() | endif

" Your newest build in each job, as of the last poll. Nothing here remembers what
" a build used to be doing: when it ended is jenkins' own answer, so every vim
" tells you the same thing no matter when it started.
let s:build_status = #{}
let g:builds_poll_secs = get(g:, "builds_poll_secs", 60)
let g:builds_notice_secs = get(g:, "builds_notice_secs", 4 * 60 * 60)

function s:PollBuilds(...)
  for job in s:jenkins_jobs
    call work#OnJenkinsResponse(s:BuildsRequest(job), function("s:OnPolledBuilds", [job]))
  endfor
endfunction

" One job's answer on its own: nothing here needs the other two, so there is no
" aggregation to keep in step. Builds come newest first.
function! s:OnPolledBuilds(job, json)
  let latest = #{}
  for build in get(a:json, "builds", [])
    if s:FindUserId(build) != g:alcatraz_ai_user
      continue
    endif
    let latest = #{status: build["building"] ? "BUILDING" : build["result"],
          \ timestamp: build["timestamp"], duration: build["duration"], url: build["url"],
          \ label: printf("%s#%s", substitute(a:job, '^aidistro_', "", ""), build["number"])}
    break
  endfor

  if get(s:build_status, a:job, #{}) == latest
    return
  endif
  let s:build_status[a:job] = latest
  redrawstatus
endfunction

" The one build worth talking about, as of the last poll.
function! s:NewestBuild()
  let builds = filter(values(copy(s:build_status)), '!empty(v:val)')
  " A build still running beats a newer one that is already over.
  let running = filter(copy(builds), 'v:val.status == "BUILDING"')
  let builds = empty(running) ? builds : running
  return empty(builds) ? #{} : sort(builds, {lhs, rhs -> rhs.timestamp - lhs.timestamp})[0]
endfunction

" Only the newest build, and only while it runs or is fresh enough to still be news.
function! work#JenkinsStatusLine()
  let build = s:NewestBuild()
  " A build you dismissed is not news in any vim, this one or the next.
  if empty(build) || build.label == get(g:, "JENKINS_DISMISSED_BUILD", "")
    return ""
  endif
  " The colour is the whole message: dim while it runs, then green or red.
  if build.status == "BUILDING"
    let hl = "DiagnosticUnnecessary"
  else
    " Jenkins says when it ended, so the news keeps for the same four hours in
    " every vim, however long ago that one was started.
    if localtime() - (build.timestamp + build.duration) / 1000 >= g:builds_notice_secs
      return ""
    endif
    let hl = build.status == "SUCCESS" ? "DiagnosticOk" : "DiagnosticError"
  endif
  return printf(" %%#%s#[%s]%%#StatusLine#", hl, build.label)
endfunction

" The link to the build the statusline is showing you: it says when the build is
" green, this is how you grab it. A running build's page is just as fetchable, so
" nothing here waits for anything. The url is all you wanted, so the statusline
" drops the build and stops colouring at you.
function! s:CopyBuildUrl()
  let build = s:NewestBuild()
  if empty(build)
    return init#Warn("Jenkins has no build of yours")
  endif
  call init#ToClipboard(build.url)
  let g:JENKINS_DISMISSED_BUILD = build.label
  redrawstatus
endfunction

" How many of the newest builds we ask for, so a stretch of failures can't make
" us page the whole job history.
let s:max_fetched_artifacts = 30
" Master commits to look at. One push can carry a merge worth of commits and only
" its tip gets built, so the newest built commit is rarely the tip.
let s:max_master_commits = 10

" What a nightly fetch is after: the jenkins project, a pattern for the artifact
" of the running device and what installs the file. The sdk name carries the
" version, so both are matched as patterns. Only the obsidian rockx boards and
" rock-mini, jenkins builds nothing for bd-pre-evt-devkit. The image job builds
" on every push, the sdk one only nightly.
function! s:GetNightlyTarget(sdk)
  if stridx(g:DEVICE, "rockx") >= 0
    let family = "rockx"
  elseif stridx(g:DEVICE, "rock-mini") >= 0
    let family = "bd"
  else
    return #{}
  endif
  if a:sdk
    return #{project: "aidistro_sdk_" .. family, label: "sdk",
          \ pattern: printf('.*%s.*toolchain.*\.sh$', g:DEVICE),
          \ install: expand("<SID>") .. "InstallSdk",
          \ executable: v:true}
  endif
  return #{project: family == "bd" ? "aidistro_bd" : "aidistro_obsidian", label: "image",
        \ pattern: printf('^rock-image-%s\.mender$', g:DEVICE),
        \ install: expand("<SID>") .. "InstallImage"}
endfunction

" Actions without the fields we asked for come back as {}, hence the defaults.
function! s:GetBuildRevision(build)
  for action in a:build["actions"]
    if has_key(action, "lastBuiltRevision")
      return action["lastBuiltRevision"]["SHA1"]
    endif
  endfor
  return ""
endfunction

" Images and sdks alike go to S3, so they are not in the build's `artifacts` but in
" the S3 action's, under a name that doubles as the download path. Sdk names carry
" a directory, hence matching the tail.
function! s:FindArtifact(build, pattern)
  for action in a:build["actions"]
    for artifact in get(action, "artifacts", [])
      if fnamemodify(artifact["name"], ":t") =~# a:pattern
        return artifact["name"]
      endif
    endfor
  endfor
  return ""
endfunction

" What jenkins says a build built cannot be trusted to be master: someone can
" build a months old revision at any time. So ask git what master is and look the
" commits up instead.
function! s:FetchNightly(sdk)
  let target = s:GetNightlyTarget(a:sdk)
  if empty(target)
    return init#Warn("No nightly build for " .. g:DEVICE)
  endif
  echo "Fetching master in " .. g:AIDISTRO .. "..."
  let cmd = ["git", "-C", g:AIDISTRO, "fetch", "origin", "master"]
  call init#OnJobExit(cmd, expand("<SID>") .. "OnMasterFetched", target)
endfunction

" FETCH_HEAD rather than origin/master: the fetch above is the only thing we can
" be sure moved, local refs are the user's business.
function! s:OnMasterFetched(target, code)
  if a:code != 0
    return init#Warn("Cannot fetch master in " .. g:AIDISTRO)
  endif
  let cmd = ["git", "-C", g:AIDISTRO, "rev-list",
        \ printf("--max-count=%d", s:max_master_commits), "FETCH_HEAD"]
  let commits = systemlist(cmd)
  if v:shell_error || empty(commits)
    return init#Warn("Cannot list master commits in " .. g:AIDISTRO)
  endif
  let req = printf(
        \ "https://jenkins.alcatraz.ai/job/%s/api/json?tree=builds[number,result,timestamp,building,url,actions[lastBuiltRevision[SHA1],artifacts[name]]]{,%d}",
        \ a:target.project, s:max_fetched_artifacts)
  call work#OnJenkinsResponse(req, function("s:OnNightlyBuilds", [a:target, commits]))
endfunction

" Builds come back newest first, so the first build of a revision wins. Images
" live in S3, so they are not in the build's `artifacts` but in the S3 action's --
" and a build can succeed for only the other machine in BUILD_MACHINE, never
" producing ours.
function! s:OnNightlyBuilds(target, commits, json)
  let builds = #{}
  for build in get(a:json, "builds", [])
    if build["building"] || build["result"] != "SUCCESS"
      continue
    endif
    let artifact = s:FindArtifact(build, a:target.pattern)
    let sha = s:GetBuildRevision(build)
    if !empty(artifact) && !empty(sha) && !has_key(builds, sha)
      let builds[sha] = #{build: build, artifact: artifact}
    endif
  endfor

  " Walk master back from the tip: jenkins builds the tip of a push, so the
  " commits that came in under it never had a build of their own.
  for behind in range(len(a:commits))
    if has_key(builds, a:commits[behind])
      let hit = builds[a:commits[behind]]
      return s:DownloadArtifact(a:target, hit.build, hit.artifact, behind)
    endif
  endfor
  call init#Warn(printf("No %s artifact built from the last %d master commits!",
        \ a:target.project, len(a:commits)))
endfunction

" A chunk holds several \r-separated redraws, so take the last percentage in it,
" space-padded so half a number matches nothing. Whole percents only.
function! s:OnFetchProgress(_0, data, _1)
  for chunk in a:data
    let percent = matchstr(chunk, '\s\zs[0-9]\+\ze\.\?[0-9]*%[^%]*$')
    let text = printf("Installing %s%%", percent)
    if !empty(percent) && text != g:statusline_dict['jenkins']
      let g:statusline_dict['jenkins'] = text
    endif
  endfor
endfunction

function! s:OnFetchExit(target, path, _0, code, _1)
  let g:statusline_dict['jenkins'] = ''
  if a:code != 0
    call delete(a:path .. ".part")
    return init#Warn("Fetching artifact failed!")
  endif
  call rename(a:path .. ".part", a:path)
  " The sdk installer arrives as a plain file, and it is what runs itself.
  if get(a:target, "executable", v:false)
    call setfperm(a:path, "rwxr-xr-x")
  endif
  call function(a:target.install)(a:path)
endfunction

" The build number in the filename keeps ~/Downloads apart and lets a refetch of
" the same build skip a gigabyte of transfer.
" Only what is missing: master down to, but not including, the commit it was built
" off. Fugitive resolves the repo from the buffer, and 'G log' opens a window of
" its own, so the edit leaves a directory listing behind for `only` to clear.
function! s:ShowBuildLog(target, behind)
  if a:behind == 0
    echo printf("The %s is at the tip of master.", a:target.label)
    return
  endif
  exe "e " .. g:AIDISTRO
  exe printf("G log -n %d FETCH_HEAD", a:behind)
  silent only
  echo printf("Commits not part of the %s: %d", a:target.label, a:behind)
endfunction

function! s:DownloadArtifact(target, build, artifact, behind)
  let path = expand(printf("~/Downloads/%d-%s",
        \ a:build["number"], fnamemodify(a:artifact, ":t")))
  call s:ShowBuildLog(a:target, a:behind)
  if filereadable(path)
    return function(a:target.install)(path)
  endif
  if !empty(get(g:statusline_dict, 'jenkins', ''))
    return init#Warn("Already fetching an artifact!")
  endif

  let url = printf("%ss3/download/%s", a:build["url"], a:artifact)
  let credentials = printf("%s:%s", g:alcatraz_ai_user, g:jenkins_token)
  " Progress goes to the statusline, so download in the background. --location
  " follows the redirect to the presigned S3 url; --fail plus the .part name keep
  " an error page or a half transfer from passing as a finished image.
  let cmd = ["curl", "--fail", "--location", "--progress-bar",
        \ "--user", credentials, "--output", path .. ".part", url]
  let g:statusline_dict['jenkins'] = "Installing 0%"
  call init#Jobstart(cmd, #{on_stderr: function("s:OnFetchProgress"),
        \ on_exit: function("s:OnFetchExit", [a:target, path])})
endfunction

command! -nargs=0 Nightly call s:FetchNightly(v:false)
command! -nargs=0 NightlySdk call s:FetchNightly(v:true)
" }}}

""""""""""""""""""""""""""""Jira"""""""""""""""""""""""""" {{{
""""""""""""""""""""""""""""""""""""""""""""""""""""""""""
let g:jira_token_file = stdpath('state') .. "/jira_token.txt"
if filereadable(g:jira_token_file)
  let g:jira_token = readfile(g:jira_token_file)[0]
  let today = strftime('%Y-%m-%d')
  if today >=# '2027-05-22'
    call init#Warn("Your jira token has expired!")
  endif
else
  call init#Warn("No jira token set up!")
  let g:jira_token = ""
endif

function! work#OnJiraResponse(query, data, cb)
  let credentials = printf("%s:%s", g:alcatraz_ai_user, g:jira_token)
  let cmd = ["curl", "--silent", "--globoff", "-u", credentials, "--get", "--data-urlencode", a:query]

  let data = ["maxResults=100"] + a:data
  for d in data
    let cmd += ["--data", d]
  endfor

  " v2 hands text fields over as wiki markup, v3 as a tree of ADF json.
  let url = "https://alcatrazai.atlassian.net/rest/api/2/search/jql"
  call add(cmd, url)
  return init#OnJobOutput(cmd, function("s:DecodeJsonResponse", [a:cb]))
endfunction

" Commenting has no field of its own, but autowatch makes you a watcher of it.
function! s:TouchedByMe()
  let fields = ["assignee = currentUser()", "assignee WAS currentUser()",
        \ "reporter = currentUser()", "creator = currentUser()",
        \ "watcher = currentUser()", "voter = currentUser()",
        \ "worklogAuthor = currentUser()"]
  return printf("(%s)", join(fields, " OR "))
endfunction

function! s:RequestIssues(filter)
  let clauses = [s:TouchedByMe()]
  if a:filter =~? '^\(SW-\)\=\d\+$'
    " A key names one issue, whoever it belongs to.
    let clauses = [printf("key = SW-%s", matchstr(a:filter, '\d\+$'))]
  elseif a:filter =~? '^\(epic\|bug\|story\|task\|sub-task\)$'
    " A type is a look across the whole project, still only the open ones.
    let clauses = [printf('issuetype = "%s"', a:filter), "statusCategory != Done"]
  elseif empty(a:filter)
    " statusCategory covers Released, DONE, Duplicate and friends.
    let clauses += ["statusCategory != Done"]
  else
    " A search is explicit, so it reaches the finished work too. text is the
    " widest net jira offers. A lone word gets a trailing wildcard.
    let needle = escape(a:filter, '"\')
    let needle ..= needle =~# '[ *?]' ? "" : "*"
    let clauses += [printf('text ~ "%s"', needle)]
  endif

  let q = printf("jql=%s ORDER BY updated DESC", join(clauses, " AND "))
  " renderedFields carries the description as html, which converts to markdown.
  call work#OnJiraResponse(q, ['fields=status,summary,description', 'expand=renderedFields'],
        \ function("s:ShowIssues"))
endfunction

function! s:ShowIssues(dict)
  let items = map(copy(a:dict["issues"]), '#{id: v:val.key, title: v:val.fields.summary,
        \ status: v:val.fields.status.name, body: v:val.fields.description,
        \ html: init#Get(v:val, "renderedFields", "description", "")}')
  let entries = map(copy(items), '#{key: v:val.id, data: v:val,
        \ text: printf("[%s] %s", v:val.status, v:val.title)}')
  " One page is all we ask for, so say when the tail was cut off.
  let title = get(a:dict, "isLast", v:true) ? "Issues" : printf("Issues (first %d)", len(items))
  call qutil#SetLazyQuickfix(entries, title, "jira", function("s:RenderIssue"))
endfunction

" Jira writes descriptions in its own wiki markup, which nothing highlights, so
" the html it renders goes through html2text to come back as markdown.
function! s:ToMarkdown(html)
  if empty(a:html)
    " html2text answers even nothing with a couple of newlines.
    return []
  endif
  let script = join(["import html2text, sys",
        \ "h = html2text.HTML2Text()",
        \ "h.body_width = 120",
        \ "h.ignore_images = True",
        \ "h.unicode_snob = True",
        \ "sys.stdout.write(h.handle(sys.stdin.read()))"], "\n")
  let lines = systemlist(["python3", "-c", script], a:html)
  return v:shell_error ? [] : lines
endfunction

function! s:RenderIssue(name, issue)
  " html2text reflows prose only, so wrap the long lines pasted into code blocks
  " on screen rather than rewriting them.
  setlocal wrap linebreak breakindent
  let markdown = s:ToMarkdown(get(a:issue, "html", ""))
  if !empty(markdown)
    let lines = markdown
    setlocal filetype=markdown
  else
    " Nothing rendered or no html2text around: the raw wiki markup will do.
    let body = type(a:issue.body) == v:t_string ? substitute(a:issue.body, "\r", "", "g") : "No description."
    let lines = split(body, "\n", v:true)
  endif
  return [printf("# %s [%s]: %s", a:issue.id, a:issue.status, a:issue.title),
        \ "https://alcatrazai.atlassian.net/browse/" .. a:issue.id, ""] + lines
endfunction

" Every unfinished issue you touched, filtered down by an argument.
command! -nargs=? Issues call s:RequestIssues(<q-args>)

" }}}

function! s:OnVimEnter()
  " Install commands for the first time. g:HOST_IP comes back from shada and may
  " be stale, so resolve the host again first.
  call s:DetermineConfig(g:HOST, function('s:OnHostChange'))
  let s:builds_timer = timer_start(g:builds_poll_secs * 1000,
        \ function("s:PollBuilds"), #{repeat: -1})
  call s:PollBuilds()
endfunction

function! s:OnVimLeave()
  if exists("s:builds_timer")
    call timer_stop(s:builds_timer)
  endif
endfunction

augroup Work
  autocmd! VimEnter * ++once call s:OnVimEnter()
  autocmd VimLeavePre * ++once call s:OnVimLeave()
augroup END

function! s:ShowShadaVars()
  let shada_vars = filter(copy(g:), 'v:key =~# ''^[A-Z][A-Z_]*$''')
  let text = map(items(shada_vars), 'printf("%s=%s", v:val[0], v:val[1])')
  call init#CustomBottomBuffer('Vars', text)
endfunction

command! -nargs=0 Vars call s:ShowShadaVars()
