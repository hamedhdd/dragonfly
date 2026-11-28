# Sends one debug command to a running dev build (Dragonfly.exe --dev) and prints its JSON state.
#   .\dragonflyctl.ps1 state | start | stop | end | notesproblem failed | sample | feed C:\clip.wav | view subtitles | capture on | show records | hide notes | quit
#   AI Service: provider gemini|offline|openrouter|zenmux|custom | ai-model hear|text|voice|notes <id> | ai-notes same|own [address] | ai-custom-only on|off | show settings ai models
#   AI Service: ai-check | ai-check-sim <unreachable|invalidKey|noCredit|mgmtKey|noModel|noJSON|deaf|busy|serverError|lowBalance|off> (state › ai.check: every step)
#   Auto-end: calls zoom.exe=Zoom|none|real | realcalls | endtimes <silence> <countdown> <grace>|off | endkeep
#   Misheard word fixes: silentlisten zh-CN | heard <text> | fixstate | fixanswer yes|no | fixlater | fixrevert <line> | fixedit <line>=<text>[|one][|keep0] | fixundo | vocabadd Morpho=Mora | vocabstate (… @<id> for another meeting)
#   Share…: share "<id>[,full][,pw]" | unshare <id> | sharesheet "<id>[,full][,pw][,names][,30|365][,go]" | sharesheet leaveout | sharesheet | shareinfo <id>
#     (quote anything with a comma: PowerShell would make it a list)
#   Folder export: export [state] | export on | off | folder C:\Notes\Dragonfly | choose (the Save where dialog) | all (Export existing) | retry   (state › export too); rename <id> <title>
#   MeetingSearch (Ctrl+F): search <text> | searchstep 1|-1   (meetings found, lines found in the shown one, the line it is on)
param([Parameter(ValueFromRemainingArguments = $true)][string[]]$Command)
$pipe = New-Object System.IO.Pipes.NamedPipeClientStream(".", "dragonfly-dev", [System.IO.Pipes.PipeDirection]::InOut)
$pipe.Connect(3000)
$writer = New-Object System.IO.StreamWriter($pipe); $writer.AutoFlush = $true
$reader = New-Object System.IO.StreamReader($pipe)
$writer.WriteLine(($Command -join " "))
$reader.ReadLine()
$pipe.Dispose()
