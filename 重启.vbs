' One-click restart: brief "please wait" popup, then silent restart.
' ChrW values spell Chinese strings so this .vbs stays pure ASCII.
Set sh = CreateObject("Wscript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")
app = fso.GetParentFolderName(WScript.ScriptFullName)
ps1 = ChrW(&H91CD) & ChrW(&H542F) & ".ps1"

' Show a short, auto-dismissing notice so the user knows restart started
' (ComfyUI cold start can take ~25-30s with no other visible feedback).
title = ChrW(&H88C5) & ChrW(&H626E) & ChrW(&H62BD) & ChrW(&H5361)   ' 装扮抽卡
msg = ChrW(&H6B63) & ChrW(&H5728) & ChrW(&H91CD) & ChrW(&H542F) & ChrW(&HFF0C) ' 正在重启，
msg = msg & ChrW(&H8BF7) & ChrW(&H7B49) & ChrW(&H5F85) & ChrW(&H7EA6) & ChrW(&H0033) & ChrW(&H0030) & ChrW(&H79D2) ' 请等待约30秒
sh.Popup msg, 3, title, 64

cmd = "powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File """ & app & "\" & ps1 & """"
sh.Run cmd, 0, False
