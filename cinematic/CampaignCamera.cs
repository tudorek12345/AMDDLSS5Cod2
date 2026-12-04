using System;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;

namespace AMDDLSS5Cod2
{
    // The SP engine exposes its ordinary console as a native Win32 window even
    // when it is hidden. Commands go through the same parser as typed commands.
    internal sealed class CampaignConsole
    {
        private delegate bool EnumCallback(IntPtr window, IntPtr context);
        [DllImport("user32.dll")] private static extern bool EnumWindows(EnumCallback callback, IntPtr context);
        [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr window, out int pid);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetClassName(IntPtr window, StringBuilder name, int count);
        [DllImport("user32.dll")] private static extern IntPtr GetDlgItem(IntPtr window, int id);
        [DllImport("user32.dll", EntryPoint = "SendMessageTimeoutW")]
        private static extern IntPtr Message(IntPtr window, uint message, IntPtr wparam, IntPtr lparam, uint flags, uint timeout, out IntPtr result);
        private readonly IntPtr input;
        private readonly IntPtr output;

        private CampaignConsole(IntPtr window)
        {
            input = GetDlgItem(window, 101);
            output = GetDlgItem(window, 100);
        }

        private static string ClassName(IntPtr window)
        {
            var name = new StringBuilder(80);
            GetClassName(window, name, name.Capacity);
            return name.ToString();
        }

        internal static CampaignConsole Find(int pid)
        {
            CampaignConsole found = null;
            EnumWindows(delegate(IntPtr window, IntPtr unused) {
                int owner;
                GetWindowThreadProcessId(window, out owner);
                if (owner == pid && ClassName(window) == "Call of Duty 2 WinConsole") {
                    var target = new CampaignConsole(window);
                    if (ClassName(target.input) == "Edit" && ClassName(target.output) == "Edit") {
                        found = target;
                        return false;
                    }
                }
                return true;
            }, IntPtr.Zero);
            return found;
        }

        private static int Send(IntPtr window, uint kind, int wparam, IntPtr lparam)
        {
            IntPtr result;
            if (Message(window, kind, (IntPtr)wparam, lparam, 2, 2000, out result) == IntPtr.Zero)
                throw new IOException("The single-player console is unavailable.");
            return result.ToInt32();
        }

        internal string Read()
        {
            int capacity = Math.Min(131072, Send(output, 14, 0, IntPtr.Zero)) + 1;
            var buffer = Marshal.AllocHGlobal(capacity * 2);
            try {
                int length = Send(output, 13, capacity, buffer);
                return Marshal.PtrToStringUni(buffer, length);
            } finally { Marshal.FreeHGlobal(buffer); }
        }

        internal bool Command(string command)
        {
            if (Send(input, 14, 0, IntPtr.Zero) != 0) return false;
            var buffer = Marshal.StringToHGlobalUni(command);
            try {
                if (Send(input, 12, 0, buffer) == 0) return false;
                Send(input, 0x102, 13, (IntPtr)1);
                return true;
            } finally { Marshal.FreeHGlobal(buffer); }
        }
    }

    public static class CampaignCamera
    {
        private const string PanSpeed = "12";

        private static string Query(CampaignConsole console, Process game, string commands, Predicate<string> complete)
        {
            string marker = "cod2cam_" + Guid.NewGuid().ToString("N");
            string line = "echo " + marker + ";" + commands;
            if (!console.Command(line)) return "";
            var timeout = Stopwatch.StartNew();
            while (!game.HasExited && timeout.ElapsedMilliseconds < 3000) {
                Thread.Sleep(100);
                string text = console.Read();
                // WinConsole echoes its input immediately, even during the
                // briefing. The engine's echo command can wait for unpause.
                int at = text.LastIndexOf("]" + line + "\r\n", StringComparison.Ordinal);
                if (at >= 0) {
                    string reply = text.Substring(at + line.Length + 3);
                    if (complete(reply)) return reply;
                }
            }
            return "";
        }

        private static string Value(string reply, string name)
        {
            return Regex.Match(reply, "(?m)^\"" + name + "\" is: \"([^\"]*)\"").Groups[1].Value;
        }

        private static bool ContainsLine(string reply, string[] options)
        {
            foreach (string value in options)
                if (Regex.IsMatch(reply, "(?im)^" + Regex.Escape(value) + @"[ \t]*\r?$")) return true;
            return false;
        }

        private static string FreshOutput(string before, string now)
        {
            if (now.StartsWith(before, StringComparison.Ordinal)) return now.Substring(before.Length);
            string tail = before.Substring(Math.Max(0, before.Length - 320));
            int at = now.LastIndexOf(tail, StringComparison.Ordinal);
            return at < 0 ? now : now.Substring(at + tail.Length);
        }

        // cl_yawspeed is archived by the original engine. On exit restore this
        // one setting if it still contains the panorama speed. Preserve the
        // original bytes of all other settings, including non-English bindings.
        private static void RestoreSpeed(string root, string profile, string prior, DateTime started)
        {
            if (String.IsNullOrEmpty(prior) || prior == PanSpeed || !ValidProfile(profile)) return;
            var path = Path.Combine(root, "main", "players", profile, "config.cfg");
            var virtualPath = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "VirtualStore", path.Substring(Path.GetPathRoot(path).Length));
            if (File.Exists(virtualPath)) path = virtualPath;
            if (!File.Exists(path) || File.GetLastWriteTimeUtc(path) < started.AddSeconds(-2)) return;
            var encoding = Encoding.GetEncoding(28591);
            string original = encoding.GetString(File.ReadAllBytes(path));
            string updated = Regex.Replace(original, @"(?im)^(?<prefix>\s*seta\s+cl_yawspeed\s+"")12(?:\.0+)?(?=""[ \t]*\r?$)",
                m => m.Groups["prefix"].Value + prior);
            if (original == updated) return;
            var tmp = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
            try {
                File.WriteAllBytes(tmp, encoding.GetBytes(updated));
                File.Replace(tmp, path, null);
            } finally { if (File.Exists(tmp)) File.Delete(tmp); }
        }

        private static bool ValidProfile(string profile)
        {
            return !String.IsNullOrEmpty(profile) && profile != "." && profile != ".." &&
                profile.IndexOfAny(Path.GetInvalidFileNameChars()) == -1;
        }

        public static void Run(int pid, string root, bool automatic, string log, string[] enabled, string[] disabled, string savePath)
        {
            root = Path.GetFullPath(root);
            if (!String.IsNullOrEmpty(savePath)) {
                var match = Regex.Match(savePath, @"\Aplayers/([^/]+)/save/(?:autosave/)?([^/]+\.svg)\z", RegexOptions.IgnoreCase);
                if (!match.Success || !ValidProfile(match.Groups[1].Value) || !ValidProfile(match.Groups[2].Value)
                    || savePath.IndexOf(';') >= 0)
                    throw new ArgumentException("Expected a single-player profile save path.");
            }
            using (var game = Process.GetProcessById(pid))
            using (var instance = new Mutex(false, "Local\\AMDDLSS5Cod2.Camera." + pid)) {
                bool acquired;
                try { acquired = instance.WaitOne(0); } catch (AbandonedMutexException) { acquired = true; }
                if (!acquired) return;
                if (!String.Equals(game.MainModule.FileName, Path.Combine(root, "CoD2SP_s.exe"), StringComparison.OrdinalIgnoreCase))
                    throw new InvalidOperationException("The selected process is not the single-player game in this folder.");
                var started = game.StartTime.ToUniversalTime();
                CampaignConsole console = null;
                string profile = "", prior = "", previous = "";
                bool active = false, loaded = false, loadingCameraSave = false;
                try {
                    File.WriteAllText(log, "Waiting for a playable campaign scene." + Environment.NewLine);
                    while (!game.WaitForExit(400)) {
                        if (console == null) {
                            console = CampaignConsole.Find(pid);
                            if (console == null) continue;
                        }
                        // A blocking map load can temporarily stop the game's
                        // window thread. Retry once it starts processing messages.
                        string now;
                        try { now = console.Read(); }
                        catch (IOException) { console = null; continue; }
                        string added = FreshOutput(previous, now);
                        previous = now;
                        if (Regex.IsMatch(added, @"(?m)^Load time: \d+ msec")) { active = false; loaded = true; }
                        if (active || !loaded) continue;
                        string state;
                        try {
                            state = Query(console, game, "sv_running;sv_cheats;cl_paused;mapname;sv_lastSaveGame;cl_yawspeed;com_playerProfile",
                                reply => Value(reply, "com_playerProfile").Length != 0);
                        } catch (IOException) { console = null; continue; }
                        string map = Value(state, "mapname");
                        if (Value(state, "sv_running") != "1" || map.Length == 0) continue;
                        // On cold startup the stock engine's devmap accepts an
                        // SVG but its internal checkpoint name is still empty.
                        // loadgame primes that name; it also disables cheats.
                        // Reload the identical, now-resolved checkpoint via
                        // devmap and wait for its own completed level load.
                        if (!String.IsNullOrEmpty(savePath) && !loadingCameraSave) {
                            if (!String.Equals(Value(state, "sv_lastSaveGame").Replace('\\','/'), savePath, StringComparison.OrdinalIgnoreCase)) continue;
                            if (!console.Command("devmap \"" + savePath + "\"")) continue;
                            File.AppendAllText(log, "Reloading selected checkpoint with camera controls." + Environment.NewLine);
                            loadingCameraSave = true;
                            loaded = false;
                            continue;
                        }
                        if (loadingCameraSave) {
                            if (Value(state, "sv_cheats") != "1" ||
                                !String.Equals(Value(state, "sv_lastSaveGame").Replace('\\','/'), savePath, StringComparison.OrdinalIgnoreCase)) continue;
                            File.AppendAllText(log, "Selected checkpoint ready for camera." + Environment.NewLine);
                            loadingCameraSave = false;
                            savePath = "";
                        }
                        if (Value(state, "cl_paused") != "0") continue;
                        if (Value(state, "sv_cheats") != "1")
                            throw new InvalidOperationException("This level requires devmap for cinematic camera controls.");
                        if (automatic && prior.Length == 0) {
                            string speed = Value(state, "cl_yawspeed");
                            profile = Value(state, "com_playerProfile");
                            double numeric;
                            if (!ValidProfile(profile) || !Double.TryParse(speed, NumberStyles.Float, CultureInfo.InvariantCulture, out numeric)) continue;
                            prior = speed;
                        }
                        Predicate<string> godResponse = reply => ContainsLine(reply, enabled) || ContainsLine(reply, disabled);
                        string godReply = Query(console, game, "god", godResponse);
                        if (ContainsLine(godReply, disabled)) godReply = Query(console, game, "god", godResponse);
                        if (!ContainsLine(godReply, enabled))
                            throw new InvalidOperationException("The game did not confirm god mode. Check developer mode and console language.");
                        string settings = "cl_freemove 1;cg_draw2D 0;cg_drawGun 0";
                        if (automatic) settings += ";cl_yawspeed " + PanSpeed + ";+left";
                        while (!game.HasExited && !console.Command(settings)) Thread.Sleep(100);
                        File.AppendAllText(log, String.Format("{0} camera active on {1}. God mode enabled.{2}",
                            automatic ? "Automatic" : "Cinematic", map, Environment.NewLine));
                        active = true;
                    }
                } finally {
                    if (automatic && prior.Length != 0) {
                        if (game.HasExited) RestoreSpeed(root, profile, prior, started);
                        else if (console != null) console.Command("-left;cl_yawspeed " + prior);
                    }
                    instance.ReleaseMutex();
                }
            }
        }
    }
}
