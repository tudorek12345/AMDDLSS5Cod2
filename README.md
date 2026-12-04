# AMDDLSS5Cod2

A Windows launcher and graphics bridge for the Steam single-player edition of Call of Duty 2. The bridge translates the game's D3D9 output with dgVoodoo2 and connects it to the AMDLSS5 2.5.0 renderer.

The campaign profile uses a 1080p neural network, two neural passes and a 30 FPS game cap. A 3840×2160 primary monitor receives a 4K game image. End opens the AMDLSS5 settings. The launcher requests frame generation off at startup.

The x86 wrapper builds with `bridge\build.cmd`. Build the x64 frame-gap correction with `bridge\helper-2.5\build.cmd <original-amdlss5_ponte64.exe>`. The helper build verifies the upstream binary and runs 16 native checks. Both builds require Visual Studio C++ Build Tools, and the helper build also requires Python 3.9 or later.

The game, model weights, dgVoodoo2 and the upstream AMDLSS5 runtime come from the user's local installations. MinHook's license accompanies its sources under `bridge/dependencies`.
