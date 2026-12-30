using System;
using System.Collections.Generic;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows.Forms;

[assembly: AssemblyTitle("БЛР ЛАЦ — устаноўка")]
[assembly: AssemblyDescription("Інсталятар раскладкі клавіятуры «БЛР ЛАЦ» (беларуская лацінка) для Windows 10/11 x64")]
[assembly: AssemblyCompany("Belarusian Latin Keyboard")]
[assembly: AssemblyProduct("Belarusian Latin Keyboard Setup")]
[assembly: AssemblyCopyright("Free to use and modify")]
[assembly: AssemblyVersion("2.1.0.0")]
[assembly: AssemblyFileVersion("2.1.0.0")]
[assembly: ComVisible(false)]

namespace BelLatSetup
{
    internal static class Program
    {
        [STAThread]
        private static int Main(string[] args)
        {
            if (args.Length >= 1)
            {
                string first = args[0].ToLowerInvariant();
                if (first == "--machine-install" || first == "--machine-uninstall")
                {
                    string logPath = args.Length >= 2 ? args[1] : "";
                    return RunMachineHelper(first == "--machine-install", logPath);
                }
            }

            string action = null;
            bool quiet = false;
            bool help = false;
            bool bad = false;
            for (int i = 0; i < args.Length; i++)
            {
                string a = args[i].ToLowerInvariant();
                if (a == "/install" || a == "-install" || a == "--install" || a == "/i")
                {
                    action = "install";
                }
                else if (a == "/uninstall" || a == "-uninstall" || a == "--uninstall" || a == "/u")
                {
                    action = "uninstall";
                }
                else if (a == "/verify" || a == "-verify" || a == "--verify" || a == "/v")
                {
                    action = "verify";
                }
                else if (a == "/quiet" || a == "-quiet" || a == "--quiet" || a == "/q" || a == "/s" || a == "-s" || a == "/silent")
                {
                    quiet = true;
                }
                else if (a == "/?" || a == "/help" || a == "-h" || a == "--help" || a == "-?")
                {
                    help = true;
                }
                else
                {
                    bad = true;
                }
            }

            if (help)
            {
                ShowUsage();
                return 0;
            }
            if (bad || (quiet && action == null))
            {
                if (!quiet) ShowUsage();
                return 2;
            }
            if (quiet)
            {
                return RunQuiet(action);
            }

            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            Application.Run(new SetupForm(action));
            return 0;
        }

        private static void ShowUsage()
        {
            MessageBox.Show(
                "BelarusianLatinKeyboard-Setup.exe — устаноўка раскладкі «БЛР ЛАЦ» (беларуская лацінка).\n\n" +
                "Без параметраў:\tграфічны інсталятар.\n" +
                "/install [/quiet]\tусталяваць раскладку.\n" +
                "/uninstall [/quiet]\tвыдаліць раскладку.\n" +
                "/verify [/quiet]\tправерыць устаноўленую раскладку.\n\n" +
                "Коды выхаду для /quiet: 0 — поспех; 1 — памылка; 2 — няправільныя параметры; 1223 — UAC адхілены; 3010 — патрэбна перазагрузка.",
                "Belarusian Latin Keyboard Setup",
                MessageBoxButtons.OK,
                MessageBoxIcon.Information);
        }

        private static int RunMachineHelper(bool install, string logPath)
        {
            List<string> lines = new List<string>();
            Action<string> log = delegate(string message)
            {
                lines.Add(DateTime.Now.ToString("HH:mm:ss") + "  " + message);
            };
            int exitCode = 0;
            try
            {
                if (!InstallerEngine.IsAdministrator())
                {
                    throw new InvalidOperationException("Патрабуюцца правы адміністратара.");
                }
                if (install)
                {
                    InstallerEngine.MachineInstall(log);
                }
                else
                {
                    bool rebootNeeded;
                    InstallerEngine.MachineUninstall(log, out rebootNeeded);
                    if (rebootNeeded) exitCode = InstallerEngine.ExitRebootRequired;
                }
            }
            catch (Exception ex)
            {
                log("ПАМЫЛКА: " + ex.Message);
                exitCode = 1;
            }
            if (!string.IsNullOrEmpty(logPath))
            {
                try
                {
                    File.WriteAllLines(logPath, lines.ToArray(), new UTF8Encoding(false));
                }
                catch
                {
                }
            }
            return exitCode;
        }

        private static int RunQuiet(string action)
        {
            Action<string> log = delegate(string message) { };
            try
            {
                if (action == "install")
                {
                    if (InstallerEngine.IsAdministrator())
                    {
                        InstallerEngine.MachineInstall(log);
                    }
                    else
                    {
                        int code = InstallerEngine.RunElevatedMachineAction(true, log);
                        if (code != 0) return code;
                    }
                    InstallerEngine.UserInstall(log);
                    return 0;
                }
                if (action == "uninstall")
                {
                    InstallerEngine.UserUninstall(log);
                    if (InstallerEngine.IsAdministrator())
                    {
                        bool rebootNeeded;
                        InstallerEngine.MachineUninstall(log, out rebootNeeded);
                        return rebootNeeded ? InstallerEngine.ExitRebootRequired : 0;
                    }
                    return InstallerEngine.RunElevatedMachineAction(false, log);
                }
                if (action == "verify")
                {
                    InstallerEngine.VerifyAll(log);
                    return 0;
                }
                return 2;
            }
            catch (Exception ex)
            {
                log("ПАМЫЛКА: " + ex.Message);
                return 1;
            }
        }
    }
}
