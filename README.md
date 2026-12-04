# AMDDLSS5Cod2

A Windows launcher and graphics bridge for the Steam single-player edition of Call of Duty 2. Choose any of the 27 campaign missions or open a checkpoint from a player profile.

![Campaign Studio with Demolition and Cinematic camera selected](docs/launcher.png)

## Open Campaign Studio

Double-click **Launch.cmd** on Windows. The launcher finds Steam app 2630 in Steam libraries and detects an existing AMDLSS5 game copy. The installation picker at the top right lets you choose between them or browse to another installation. To create a desktop shortcut, run `.\tools\Install-Shortcut.ps1` from PowerShell.

Select **Missions** or **Saved games**, choose an entry, and select a camera mode before launching. For a cinematic save the launcher loads the selected checkpoint, then reopens that same checkpoint with developer controls enabled. Start the mission at the final briefing prompt if it appears. The launcher reports when the game confirms god mode.

| Mode | In the game |
| --- | --- |
| Standard gameplay | Play with the normal campaign controls. |
| Cinematic camera | Fly with the movement keys and aim with the mouse. God mode is active and the HUD and weapon are hidden. |
| Automatic camera | The camera pans at 12 degrees per second from the current viewpoint. You can reposition it with the movement keys. It uses the same god mode and HUD settings as the manual camera. |

**Add saves** imports CoD2 single-player `.svg` files into the selected installation. **Keep copy** gives a checkpoint a name so you can return to it after the game rotates its autosaves. Duplicate names get a numbered suffix. Saved games stay on your machine.

## Optional AMDLSS5 setup

The regular Steam installation can launch missions and camera sessions directly. To create a separate graphics-enabled copy, install AMDLSS5 2.5.0 locally, extract the 32-bit Direct3D 9 DLL from dgVoodoo2 **2.87.6**, and run the following in 64-bit Windows PowerShell from the repository root.

```powershell
.\tools\Install-Bridge.ps1 -DgVoodooD3D9 'D:\Downloads\dgVoodoo2\MS\x86\D3D9.dll'
```

The path above is an example. Setup discovers the Steam game, verifies the supported executable and renderer versions, builds the project, and creates the copy under `%LOCALAPPDATA%\AMDLSS5\CallOfDuty2\Game`. It links the original game archives on the same volume or copies them across volumes. Restart or refresh Campaign Studio to select **AMDLSS5**. An existing installation can be selected immediately.

The campaign profile uses a 1080p neural network, two neural passes and a 30 FPS game cap. A 3840×2160 primary monitor receives a 4K game image. End opens the AMDLSS5 settings. The launcher requests frame generation off at startup.

If the Steam renderer reports `GetDeviceCaps failed: Not available`, select the prepared **AMDLSS5** installation. Its dgVoodoo2 translation path also supports the launcher’s camera and save controls.

The installer and native builds require Visual Studio C++ Build Tools with x86/x64 support, the Windows SDK, and Python 3.9 or later. To build the components separately, run `bridge\build.cmd` for the x86 wrapper and `bridge\helper-2.5\build.cmd <original-amdlss5_ponte64.exe>` for the x64 frame-gap correction. The helper build verifies the upstream binary and runs 16 native checks.

The game, model weights, dgVoodoo2 and the upstream AMDLSS5 runtime come from the user's local installations. The bridge translates D3D9 with dgVoodoo2 and connects it to the AMDLSS5 renderer. MinHook's license accompanies its sources under `bridge/dependencies`. [AMDLSS5 project](https://github.com/Wehaveall/AMDLSS5)

## Headless launcher check

Run `powershell -NoProfile -STA -ExecutionPolicy Bypass -File .\tests\Launcher-Smoke.ps1` to check mission search, camera selection, save import and named copies. The check constructs the launcher offscreen and uses a temporary profile.
