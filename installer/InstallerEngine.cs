using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Text;
using System.Threading;
using Microsoft.Win32;

namespace BelLatSetup
{
    public enum SetupState
    {
        NotInstalled,
        Installed,
        Partial,
        Broken,
        Conflict
    }

    public sealed class SetupStatus
    {
        public SetupState State;
        public string Detail;
        public bool OurKeyExists;
        public bool UserBound;
        public bool FilesOk;
        public bool FilesMatchEmbedded;
        public bool CanInstall;
        public bool CanUninstall;
        public bool CanVerify;
    }

    internal sealed class KeyExpectation
    {
        public string Vk;
        public int Base;
        public int Shift;
        public int Attr;
        public int Ctrl;
        public int AltGr;
        public int AltGrShift;
    }

    public static class InstallerEngine
    {
        public const string KbdName = "kbdblat";
        public const string DllName = "kbdblat.dll";
        public const string DisplayName = "БЛР ЛАЦ";
        public const string LanguageName = "Беларуская (Беларусь)";
        public const string LanguageTag = "be";
        public const string LangId = "0423";
        public const string Klid = "a0000423";
        public const string LayoutId = "0A23";
        public const string Tip = "0423:a0000423";
        public const string ProductCode = "{6E2D9A7C-4B1F-4C8E-9D3A-7F5B2C1E8A90}";
        public const string LayoutsSubKey = @"SYSTEM\CurrentControlSet\Control\Keyboard Layouts";
        public const string UserProfileSubKey = @"Control Panel\International\User Profile";
        public const string PreloadSubKey = @"Keyboard Layout\Preload";
        public const string ResX64 = "BelLat.kbdblat.x64.dll";
        public const string ResWow64 = "BelLat.kbdblat.wow64.dll";
        public const int ExitRebootRequired = 3010;
        private const int WchNone = 0xF000;
        private const uint MoveFileDelayUntilReboot = 0x00000004;
        private const uint KlfNotTellShell = 0x00000080;
        private const int ErrorCancelled = 1223;

        [DllImport("input.dll", CharSet = CharSet.Unicode, SetLastError = true, ExactSpelling = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool InstallLayoutOrTip(string psz, uint dwFlags);

        [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true, ExactSpelling = true)]
        private static extern IntPtr LoadKeyboardLayoutW(string pwszKLID, uint flags);

        [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true, ExactSpelling = true)]
        private static extern int ToUnicodeEx(uint wVirtKey, uint wScanCode, byte[] lpKeyState, StringBuilder pwszBuff, int cchBuff, uint wFlags, IntPtr dwhkl);

        [DllImport("user32.dll", SetLastError = true, ExactSpelling = true)]
        private static extern uint MapVirtualKeyW(uint uCode, uint uMapType);

        [DllImport("shlwapi.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
        private static extern int SHLoadIndirectString(string pszSource, StringBuilder pszOutBuf, int cchOutBuf, IntPtr ppvReserved);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true, ExactSpelling = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool MoveFileExW(string lpExistingFileName, string lpNewFileName, uint dwFlags);

        public static bool IsAdministrator()
        {
            using (WindowsIdentity identity = WindowsIdentity.GetCurrent())
            {
                WindowsPrincipal principal = new WindowsPrincipal(identity);
                return principal.IsInRole(WindowsBuiltInRole.Administrator);
            }
        }

        private static RegistryKey OpenHklm64()
        {
            return RegistryKey.OpenBaseKey(RegistryHive.LocalMachine, RegistryView.Registry64);
        }

        private static string System32Path
        {
            get { return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), DllName); }
        }

        private static string SysWow64Path
        {
            get
            {
                string windows = Environment.GetFolderPath(Environment.SpecialFolder.Windows);
                return Path.Combine(Path.Combine(windows, "SysWOW64"), DllName);
            }
        }

        private static string GetString(RegistryKey key, string name)
        {
            if (key == null) return "";
            object value = key.GetValue(name, null, RegistryValueOptions.DoNotExpandEnvironmentNames);
            return value as string ?? "";
        }

        private static bool Same(string a, string b)
        {
            return string.Equals(a ?? "", b ?? "", StringComparison.OrdinalIgnoreCase);
        }

        public static byte[] GetEmbeddedX64()
        {
            return ReadResource(ResX64);
        }

        public static byte[] GetEmbeddedWow64()
        {
            return ReadResource(ResWow64);
        }

        private static byte[] ReadResource(string name)
        {
            Assembly asm = Assembly.GetExecutingAssembly();
            using (Stream stream = asm.GetManifestResourceStream(name))
            {
                if (stream == null)
                {
                    throw new InvalidOperationException("У інсталятары няма ўбудаванага рэсурсу " + name + ".");
                }
                using (MemoryStream memory = new MemoryStream())
                {
                    stream.CopyTo(memory);
                    return memory.ToArray();
                }
            }
        }

        internal static int PeMachine(byte[] data)
        {
            if (data == null || data.Length < 0x40 || data[0] != (byte)'M' || data[1] != (byte)'Z')
            {
                throw new InvalidDataException("Файл не з'яўляецца PE-вобразам.");
            }
            int peOffset = BitConverter.ToInt32(data, 0x3C);
            if (peOffset < 0 || peOffset + 6 > data.Length ||
                data[peOffset] != (byte)'P' || data[peOffset + 1] != (byte)'E' ||
                data[peOffset + 2] != 0 || data[peOffset + 3] != 0)
            {
                throw new InvalidDataException("Няправільная PE-сігнатура.");
            }
            return (int)BitConverter.ToUInt16(data, peOffset + 4);
        }

        private static string Sha256Hex(byte[] data)
        {
            using (SHA256 sha = SHA256.Create())
            {
                byte[] hash = sha.ComputeHash(data);
                StringBuilder sb = new StringBuilder(hash.Length * 2);
                for (int i = 0; i < hash.Length; i++)
                {
                    sb.Append(hash[i].ToString("X2"));
                }
                return sb.ToString();
            }
        }

        private static bool BytesEqual(byte[] a, byte[] b)
        {
            if (a == null || b == null || a.Length != b.Length) return false;
            for (int i = 0; i < a.Length; i++)
            {
                if (a[i] != b[i]) return false;
            }
            return true;
        }

        private static bool FileMatches(string path, byte[] expected)
        {
            try
            {
                if (!File.Exists(path)) return false;
                FileInfo info = new FileInfo(path);
                if (info.Length != expected.Length) return false;
                return BytesEqual(File.ReadAllBytes(path), expected);
            }
            catch
            {
                return false;
            }
        }

        private static bool HasUserProfileTip(out string foundSubKey)
        {
            foundSubKey = null;
            try
            {
                using (RegistryKey root = Registry.CurrentUser.OpenSubKey(UserProfileSubKey, false))
                {
                    if (root == null) return false;
                    foreach (string subName in root.GetSubKeyNames())
                    {
                        using (RegistryKey sub = root.OpenSubKey(subName, false))
                        {
                            if (sub == null) continue;
                            foreach (string valueName in sub.GetValueNames())
                            {
                                if (Same(valueName, Tip))
                                {
                                    foundSubKey = subName;
                                    return true;
                                }
                            }
                        }
                    }
                }
            }
            catch
            {
            }
            return false;
        }

        private static Dictionary<string, string> ReadSubstitutes()
        {
            Dictionary<string, string> map = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            try
            {
                using (RegistryKey sub = Registry.CurrentUser.OpenSubKey(@"Keyboard Layout\Substitutes", false))
                {
                    if (sub != null)
                    {
                        foreach (string name in sub.GetValueNames())
                        {
                            string target = sub.GetValue(name, null) as string;
                            if (target != null) map[name] = target;
                        }
                    }
                }
            }
            catch
            {
            }
            return map;
        }

        // Windows 11 часта захоўвае ў Preload substitute-ID (d0010423 -> a0000423), а не сам KLID.
        private static bool TryGetPreloadMatch(out string detail)
        {
            detail = null;
            Dictionary<string, string> substitutes = ReadSubstitutes();
            try
            {
                using (RegistryKey preload = Registry.CurrentUser.OpenSubKey(PreloadSubKey, false))
                {
                    if (preload == null) return false;
                    foreach (string valueName in preload.GetValueNames())
                    {
                        string value = preload.GetValue(valueName, null) as string ?? "";
                        if (Same(value, Klid))
                        {
                            detail = value;
                            return true;
                        }
                        string target;
                        if (substitutes.TryGetValue(value, out target) && Same(target, Klid))
                        {
                            detail = value + " -> " + target;
                            return true;
                        }
                    }
                }
            }
            catch
            {
            }
            return false;
        }

        private static bool HasPreloadKlid()
        {
            string detail;
            return TryGetPreloadMatch(out detail);
        }

        private static string FindForeignLayoutIdOwner(RegistryKey layouts)
        {
            if (layouts == null) return null;
            foreach (string name in layouts.GetSubKeyNames())
            {
                if (Same(name, Klid)) continue;
                using (RegistryKey other = layouts.OpenSubKey(name, false))
                {
                    if (other == null) continue;
                    string id = GetString(other, "Layout Id");
                    if (Same(id, LayoutId))
                    {
                        string text = GetString(other, "Layout Text");
                        return name + " (\"" + text + "\")";
                    }
                }
            }
            return null;
        }

        public static SetupStatus GetStatus()
        {
            SetupStatus status = new SetupStatus();
            try
            {
                byte[] x64 = GetEmbeddedX64();
                byte[] wow64 = GetEmbeddedWow64();
                if (PeMachine(x64) != 0x8664 || PeMachine(wow64) != 0x014C)
                {
                    throw new InvalidDataException("Убудаваныя DLL маюць няправільную архітэктуру.");
                }
                bool ourKey = false;
                bool conflict = false;
                string conflictDetail = "";

                using (RegistryKey hklm = OpenHklm64())
                {
                    using (RegistryKey layouts = hklm.OpenSubKey(LayoutsSubKey, false))
                    {
                        if (layouts == null)
                        {
                            conflict = true;
                            conflictDetail = "У рэестры не знойдзеная галінка Keyboard Layouts.";
                        }
                        else
                        {
                            using (RegistryKey ours = layouts.OpenSubKey(Klid, false))
                            {
                                if (ours != null)
                                {
                                    string file = GetString(ours, "Layout File");
                                    string id = GetString(ours, "Layout Id");
                                    if (Same(file, DllName) && Same(id, LayoutId))
                                    {
                                        ourKey = true;
                                    }
                                    else
                                    {
                                        conflict = true;
                                        conflictDetail = "Ключ HKLM\\...\\Keyboard Layouts\\" + Klid + " ужо заняты іншай раскладкай (Layout File=\"" + file + "\", Layout Id=\"" + id + "\"). Устаноўка спыненая, каб нічога не пашкодзіць.";
                                    }
                                }
                            }
                            if (!conflict && !ourKey)
                            {
                                string owner = FindForeignLayoutIdOwner(layouts);
                                if (owner != null)
                                {
                                    conflict = true;
                                    conflictDetail = "Layout Id " + LayoutId + " ужо выкарыстоўваецца раскладкай " + owner + ". Змяніце LayoutId у common.ps1 і перасабярыце інсталятар.";
                                }
                            }
                        }
                    }
                }

                // Для стану "устаноўлена" дастаткова наяўнасці файлаў: яны могуць быць іншай зборкай
                // (напрыклад, пасля перасаборкі праекта). Паводзіны правярае VerifyAll праз ToUnicodeEx.
                bool x64Exists = File.Exists(System32Path);
                bool wowExists = File.Exists(SysWow64Path);
                bool filesOk = x64Exists && wowExists;
                bool filesMatch = filesOk && FileMatches(System32Path, x64) && FileMatches(SysWow64Path, wow64);
                string subKey;
                bool profileOk = HasUserProfileTip(out subKey);
                bool preloadOk = HasPreloadKlid();
                bool userBound = profileOk && preloadOk;

                status.OurKeyExists = ourKey;
                status.FilesOk = filesOk;
                status.FilesMatchEmbedded = filesMatch;
                status.UserBound = userBound;

                if (conflict)
                {
                    status.State = SetupState.Conflict;
                    status.Detail = conflictDetail;
                    return status;
                }

                if (ourKey && filesOk && userBound)
                {
                    status.State = SetupState.Installed;
                    status.Detail = "Раскладка даступная ў Win+Space пад мовай «Беларуская (Беларусь)» як «БЛР ЛАЦ».";
                    status.CanInstall = true;
                    status.CanUninstall = true;
                    status.CanVerify = true;
                }
                else if (ourKey && filesOk)
                {
                    status.State = SetupState.Partial;
                    status.Detail = "DLL і запіс у сістэме ёсць, але раскладка не прывязаная да вашага профілю карыстальніка. Націсніце «Усталяваць».";
                    status.CanInstall = true;
                    status.CanUninstall = true;
                }
                else if (ourKey && !filesOk)
                {
                    status.State = SetupState.Broken;
                    status.Detail = "Запіс у рэестры ёсць, але DLL у System32 і/або SysWOW64 адсутнічае. Націсніце «Усталяваць» для аднаўлення.";
                    status.CanInstall = true;
                    status.CanUninstall = true;
                }
                else if (!ourKey && (userBound || x64Exists || wowExists))
                {
                    status.State = SetupState.Partial;
                    status.Detail = "Знойдзеныя няпоўныя сляды папярэдняй устаноўкі (профіль або файлы без рэгістрацыі ў HKLM). Націсніце «Усталяваць» або «Выдаліць».";
                    status.CanInstall = true;
                    status.CanUninstall = true;
                }
                else
                {
                    status.State = SetupState.NotInstalled;
                    status.Detail = "Націсніце «Усталяваць», каб дадаць раскладку. Спатрэбіцца пацверджанне UAC.";
                    status.CanInstall = true;
                    status.CanUninstall = false;
                }
            }
            catch (Exception ex)
            {
                status.State = SetupState.Broken;
                status.Detail = "Не ўдалося вызначыць стан устаноўкі: " + ex.Message;
                status.CanInstall = false;
                status.CanUninstall = false;
                status.CanVerify = false;
            }
            return status;
        }

        private static void InstallBinary(string label, string destination, byte[] content, Action<string> log)
        {
            string dir = Path.GetDirectoryName(destination);
            if (!Directory.Exists(dir))
            {
                throw new DirectoryNotFoundException("Не існуе каталог прызначэння: " + dir);
            }
            if (FileMatches(destination, content))
            {
                log(label + ": " + destination + " ужо актуальны (" + content.Length + " байт).");
                return;
            }
            string temp = Path.Combine(dir, DllName + ".new");
            try
            {
                File.WriteAllBytes(temp, content);
                try
                {
                    if (File.Exists(destination))
                    {
                        log(label + ": абнаўляем " + destination + "...");
                        File.Copy(temp, destination, true);
                    }
                    else
                    {
                        log(label + ": капіюем " + destination + "...");
                        File.Move(temp, destination);
                    }
                }
                catch (UnauthorizedAccessException ex)
                {
                    throw new IOException("Няма правоў запісаць " + destination + ". Запусціце інсталятар з правамі адміністратара.", ex);
                }
                catch (IOException ex)
                {
                    throw new IOException("Не ўдалося запісаць " + destination + ". Калі раскладка ўжо выкарыстоўваецца, спачатку выдаліце яе і перазагрузіце Windows. " + ex.Message, ex);
                }
                log(label + ": гатова — " + destination + " (" + content.Length + " байт, SHA-256 " + Sha256Hex(content).Substring(0, 16) + "...).");
            }
            finally
            {
                try
                {
                    if (File.Exists(temp)) File.Delete(temp);
                }
                catch
                {
                }
            }
        }

        public static void MachineInstall(Action<string> log)
        {
            if (!IsAdministrator())
            {
                throw new InvalidOperationException("Для рэгістрацыі ў сістэме патрэбныя правы адміністратара.");
            }

            log("Праверка ўбудаваных DLL...");
            byte[] x64 = GetEmbeddedX64();
            byte[] wow64 = GetEmbeddedWow64();
            if (PeMachine(x64) != 0x8664)
            {
                throw new InvalidDataException("Убудаваная x64 DLL мае няправільную архітэктуру.");
            }
            if (PeMachine(wow64) != 0x014C)
            {
                throw new InvalidDataException("Убудаваная WOW64 DLL мае няправільную архітэктуру.");
            }
            log("x64 DLL: " + x64.Length + " байт, SHA-256 " + Sha256Hex(x64).Substring(0, 16) + "...");
            log("WOW64 DLL: " + wow64.Length + " байт, SHA-256 " + Sha256Hex(wow64).Substring(0, 16) + "...");

            bool x64Existed = File.Exists(System32Path);
            bool wowExisted = File.Exists(SysWow64Path);
            bool keyExisted = false;
            bool filesChanged = false;

            using (RegistryKey hklm = OpenHklm64())
            {
                using (RegistryKey layouts = hklm.OpenSubKey(LayoutsSubKey, true))
                {
                    if (layouts == null)
                    {
                        throw new InvalidOperationException("У рэестры не знойдзеная галінка HKLM\\SYSTEM\\CurrentControlSet\\Control\\Keyboard Layouts.");
                    }

                    bool ours = false;
                    using (RegistryKey existing = layouts.OpenSubKey(Klid, false))
                    {
                        if (existing != null)
                        {
                            keyExisted = true;
                            string file = GetString(existing, "Layout File");
                            string id = GetString(existing, "Layout Id");
                            if (!Same(file, DllName) || !Same(id, LayoutId))
                            {
                                throw new InvalidOperationException("Ключ HKLM\\...\\Keyboard Layouts\\" + Klid + " ужо заняты іншай раскладкай (Layout File=\"" + file + "\", Layout Id=\"" + id + "\"). Устаноўка спыненая.");
                            }
                            ours = true;
                            log("Ключ " + Klid + " ужо існуе і належыць гэтай раскладцы — абнаўляем яго.");
                        }
                    }

                    if (!ours)
                    {
                        string owner = FindForeignLayoutIdOwner(layouts);
                        if (owner != null)
                        {
                            throw new InvalidOperationException("Layout Id " + LayoutId + " ужо выкарыстоўваецца раскладкай " + owner + ". Устаноўка спыненая.");
                        }
                    }

                    try
                    {
                        InstallBinary("x64", System32Path, x64, log);
                        filesChanged = true;
                        InstallBinary("WOW64", SysWow64Path, wow64, log);

                        using (RegistryKey key = layouts.CreateSubKey(Klid))
                        {
                            if (key == null)
                            {
                                throw new InvalidOperationException("Не ўдалося стварыць ключ рэестра " + Klid + ".");
                            }
                            key.SetValue("Layout Text", DisplayName, RegistryValueKind.String);
                            key.SetValue("Layout File", DllName, RegistryValueKind.String);
                            key.SetValue("Layout Id", LayoutId, RegistryValueKind.String);
                            key.SetValue("Layout Product Code", ProductCode, RegistryValueKind.String);
                            // Назва раскладкі — просты радок REG_SZ: не залежыць ад рэсурсу DLL і абнаўляецца без замены файла.
                            key.SetValue("Layout Display Name", DisplayName, RegistryValueKind.String);
                            key.SetValue("Custom Language Name", LanguageName, RegistryValueKind.String);
                            key.SetValue("Custom Language Display Name", "@%SystemRoot%\\System32\\" + DllName + ",-1100", RegistryValueKind.ExpandString);
                        }
                    }
                    catch
                    {
                        if (!keyExisted)
                        {
                            try { layouts.DeleteSubKeyTree(Klid, false); } catch { }
                        }
                        if (filesChanged)
                        {
                            try { if (!x64Existed && File.Exists(System32Path)) File.Delete(System32Path); } catch { }
                            try { if (!wowExisted && File.Exists(SysWow64Path)) File.Delete(SysWow64Path); } catch { }
                        }
                        throw;
                    }
                }
            }

            log("Зарэгістравана: HKLM\\SYSTEM\\CurrentControlSet\\Control\\Keyboard Layouts\\" + Klid);
            log("Layout Text = \"" + DisplayName + "\"; Layout File = " + DllName + "; Layout Id = " + LayoutId + ".");
            log("Layout Display Name = \"" + DisplayName + "\" (REG_SZ).");
        }

        public static void MachineUninstall(Action<string> log, out bool rebootNeeded)
        {
            if (!IsAdministrator())
            {
                throw new InvalidOperationException("Для выдалення з сістэмы патрэбныя правы адміністратара.");
            }

            rebootNeeded = false;

            using (RegistryKey hklm = OpenHklm64())
            {
                using (RegistryKey layouts = hklm.OpenSubKey(LayoutsSubKey, true))
                {
                    if (layouts == null)
                    {
                        log("Галінка HKLM\\...\\Keyboard Layouts не знойдзеная.");
                    }
                    else
                    {
                        bool exists = false;
                        using (RegistryKey existing = layouts.OpenSubKey(Klid, false))
                        {
                            if (existing != null)
                            {
                                exists = true;
                                string file = GetString(existing, "Layout File");
                                string id = GetString(existing, "Layout Id");
                                if (!Same(file, DllName))
                                {
                                    throw new InvalidOperationException("Ключ HKLM\\...\\Keyboard Layouts\\" + Klid + " належыць іншай раскладцы (Layout File=\"" + file + "\"). Выдаленне спынена.");
                                }
                                if (id.Length > 0 && !Same(id, LayoutId))
                                {
                                    throw new InvalidOperationException("Ключ HKLM\\...\\Keyboard Layouts\\" + Klid + " мае іншы Layout Id (\"" + id + "\", чакаўся \"" + LayoutId + "\"). Выдаленне спынена.");
                                }
                            }
                        }
                        if (exists)
                        {
                            layouts.DeleteSubKeyTree(Klid, false);
                            log("Выдалены ключ HKLM\\SYSTEM\\CurrentControlSet\\Control\\Keyboard Layouts\\" + Klid + ".");
                        }
                        else
                        {
                            log("Ключ " + Klid + " ужо адсутнічае.");
                        }
                    }
                }
            }

            string[] targets = new string[] { System32Path, SysWow64Path };
            for (int i = 0; i < targets.Length; i++)
            {
                string target = targets[i];
                if (!File.Exists(target))
                {
                    log("Файл ужо адсутнічае: " + target + ".");
                    continue;
                }
                try
                {
                    File.Delete(target);
                    log("Выдалены файл: " + target + ".");
                }
                catch (Exception ex)
                {
                    if (MoveFileExW(target, null, MoveFileDelayUntilReboot))
                    {
                        rebootNeeded = true;
                        log("Файл заняты працэсам: " + target + ". Яго выдаленне запланавана на наступную перазагрузку Windows.");
                    }
                    else
                    {
                        int err = Marshal.GetLastWin32Error();
                        throw new IOException("Не ўдалося выдаліць " + target + " (" + ex.Message + ") і не ўдалося запланаваць выдаленне пры перазагрузцы (MoveFileEx error " + err + ").", ex);
                    }
                }
            }
        }

        public static void UserInstall(Action<string> log)
        {
            log("Прывязка да беларускай мовы (be-BY) у профілі карыстальніка: " + Tip + "...");
            bool ok = InstallLayoutOrTip(Tip, 0);
            if (!ok)
            {
                int err = Marshal.GetLastWin32Error();
                throw new InvalidOperationException("InstallLayoutOrTip(\"" + Tip + "\", 0) вярнула FALSE (Win32 error " + err + "). Машынная частка можа быць зарэгістраваная, але раскладка не дададзеная ў профіль.");
            }
            Thread.Sleep(250);

            string subKey;
            if (!HasUserProfileTip(out subKey))
            {
                throw new InvalidOperationException("Пасля InstallLayoutOrTip запіс " + Tip + " не з'явіўся ў HKCU\\" + UserProfileSubKey + ".");
            }
            log("Профіль: HKCU\\" + UserProfileSubKey + "\\" + subKey + " -> " + Tip + ".");

            string preloadDetail;
            if (TryGetPreloadMatch(out preloadDetail))
            {
                log("Preload: " + preloadDetail + " зарэгістраваны для аўтазагрузкі.");
            }
            else
            {
                log("Увага: у HKCU\\" + PreloadSubKey + " няма " + Klid + " (ні напрамую, ні праз Substitutes) — раскладка можа не захавацца пасля перазагрузкі.");
            }

            IntPtr hkl = LoadKeyboardLayoutW(Klid, KlfNotTellShell);
            if (hkl == IntPtr.Zero)
            {
                int err = Marshal.GetLastWin32Error();
                log("Увага: LoadKeyboardLayout не загрузіла раскладку адразу (памылка " + err + "). Магчыма, патрэбны выхад і паўторны ўваход у сістэму.");
            }
            else
            {
                log("Раскладка загружаная ў бягучую сесію (HKL 0x" + hkl.ToInt64().ToString("X") + ").");
            }
        }

        private static int RemoveUserProfileTip(Action<string> log)
        {
            int removed = 0;
            using (RegistryKey root = Registry.CurrentUser.OpenSubKey(UserProfileSubKey, true))
            {
                if (root == null) return 0;
                string[] subNames = root.GetSubKeyNames();
                for (int i = 0; i < subNames.Length; i++)
                {
                    using (RegistryKey sub = root.OpenSubKey(subNames[i], true))
                    {
                        if (sub == null) continue;
                        string[] valueNames = sub.GetValueNames();
                        for (int j = 0; j < valueNames.Length; j++)
                        {
                            if (Same(valueNames[j], Tip))
                            {
                                sub.DeleteValue(valueNames[j], false);
                                log("Выдалены запіс профілю: " + subNames[i] + "\\" + valueNames[j] + ".");
                                removed++;
                            }
                        }
                    }
                }
            }
            return removed;
        }

        private sealed class PreloadEntry
        {
            public int Number;
            public string Value;
        }

        private static bool RemovePreloadKlid(Action<string> log)
        {
            Dictionary<string, string> substitutes = ReadSubstitutes();
            bool changed = false;

            using (RegistryKey preload = Registry.CurrentUser.OpenSubKey(PreloadSubKey, true))
            {
                if (preload != null)
                {
                    List<PreloadEntry> entries = new List<PreloadEntry>();
                    bool hadOurKlid = false;
                    string[] valueNames = preload.GetValueNames();
                    for (int i = 0; i < valueNames.Length; i++)
                    {
                        string value = preload.GetValue(valueNames[i], null) as string ?? "";
                        bool isOurs = Same(value, Klid);
                        string target;
                        if (!isOurs && substitutes.TryGetValue(value, out target) && Same(target, Klid))
                        {
                            isOurs = true;
                        }
                        if (isOurs)
                        {
                            hadOurKlid = true;
                            continue;
                        }
                        int number;
                        if (int.TryParse(valueNames[i], out number) && value.Length > 0)
                        {
                            PreloadEntry entry = new PreloadEntry();
                            entry.Number = number;
                            entry.Value = value;
                            entries.Add(entry);
                        }
                    }
                    if (hadOurKlid)
                    {
                        for (int i = 0; i < valueNames.Length; i++)
                        {
                            preload.DeleteValue(valueNames[i], false);
                        }
                        entries.Sort(delegate(PreloadEntry a, PreloadEntry b) { return a.Number.CompareTo(b.Number); });
                        for (int i = 0; i < entries.Count; i++)
                        {
                            preload.SetValue((i + 1).ToString(), entries[i].Value, RegistryValueKind.String);
                        }
                        log("Выдалены запіс нашай раскладкі з HKCU\\" + PreloadSubKey + ".");
                        changed = true;
                    }
                }
            }

            using (RegistryKey subs = Registry.CurrentUser.OpenSubKey(@"Keyboard Layout\Substitutes", true))
            {
                if (subs != null)
                {
                    string[] names = subs.GetValueNames();
                    for (int i = 0; i < names.Length; i++)
                    {
                        string target = subs.GetValue(names[i], null) as string ?? "";
                        if (Same(names[i], Klid) || Same(target, Klid))
                        {
                            subs.DeleteValue(names[i], false);
                            log("Выдалены Substitute: " + names[i] + " -> " + target + ".");
                            changed = true;
                        }
                    }
                }
            }
            return changed;
        }

        public static void UserUninstall(Action<string> log)
        {
            log("Выдаленне раскладкі з профілю карыстальніка (" + Tip + ")...");
            try
            {
                bool ok = InstallLayoutOrTip(Tip, 1);
                if (ok)
                {
                    log("InstallLayoutOrTip(..., ILOT_UNINSTALL) выканана.");
                }
                else
                {
                    log("InstallLayoutOrTip(..., ILOT_UNINSTALL) вярнула FALSE — выконваем кантраляваную зачыстку HKCU.");
                }
            }
            catch (Exception ex)
            {
                log("Памылка выкліку InstallLayoutOrTip: " + ex.Message + " — выконваем кантраляваную зачыстку HKCU.");
            }
            Thread.Sleep(250);

            int removed = RemoveUserProfileTip(log);
            if (removed == 0)
            {
                log("У User Profile не засталося нашага запісу (уже выдалены).");
            }
            if (!RemovePreloadKlid(log))
            {
                log("У Preload/Substitutes нашага KLID няма (уже выдалены).");
            }
            log("Профіль карыстальніка ачышчаны (іншыя раскладкі і мовы не закраналіся).");
        }

        internal static string Translate(IntPtr hkl, int vk, bool ctrl, bool alt, bool shift, bool caps)
        {
            byte[] state = new byte[256];
            if (ctrl) state[0x11] = 0x80;
            if (alt) state[0x12] = 0x80;
            if (shift) state[0x10] = 0x80;
            if (caps) state[0x14] = 0x01;
            uint sc = MapVirtualKeyW((uint)vk, 0);
            StringBuilder sb = new StringBuilder(8);
            int rc = ToUnicodeEx((uint)vk, sc, state, sb, 8, 0, hkl);
            if (rc < 0) return "-1";
            if (rc == 0) return "";
            return sb.ToString(0, rc);
        }

        private static KeyExpectation K(string vk, int baseCode, int shiftCode, int attr = 0, int ctrl = WchNone, int altGr = WchNone, int altGrShift = WchNone)
        {
            KeyExpectation e = new KeyExpectation();
            e.Vk = vk;
            e.Base = baseCode;
            e.Shift = shiftCode;
            e.Attr = attr;
            e.Ctrl = ctrl;
            e.AltGr = altGr;
            e.AltGrShift = altGrShift;
            return e;
        }

        internal static List<KeyExpectation> GetExpectedLayout()
        {
            List<KeyExpectation> e = new List<KeyExpectation>();

            // Верхні рад лічбаў і знакаў прыпынку (US QWERTY). VK для лічбаў = ASCII-код сімвала.
            e.Add(K("31", 0x31, 0x21)); // 1 !
            e.Add(K("32", 0x32, 0x40)); // 2 @
            e.Add(K("33", 0x33, 0x23)); // 3 #
            e.Add(K("34", 0x34, 0x24)); // 4 $
            e.Add(K("35", 0x35, 0x25)); // 5 %
            e.Add(K("36", 0x36, 0x5E)); // 6 ^
            e.Add(K("37", 0x37, 0x26)); // 7 &
            e.Add(K("38", 0x38, 0x2A)); // 8 *
            e.Add(K("39", 0x39, 0x28)); // 9 (
            e.Add(K("30", 0x30, 0x29)); // 0 )
            e.Add(K("BD", 0x2D, 0x5F, 0, WchNone, 0x2014, WchNone)); // - _ -> —
            e.Add(K("BB", 0x3D, 0x2B)); // = +

            // Верхні літарны рад
            e.Add(K("51", 0x71, 0x51, 1)); // Q
            e.Add(K("57", 0x77, 0x57, 1)); // W
            e.Add(K("45", 0x65, 0x45, 1)); // E
            e.Add(K("52", 0x72, 0x52, 1)); // R
            e.Add(K("54", 0x74, 0x54, 1)); // T
            e.Add(K("59", 0x79, 0x59, 1)); // Y
            e.Add(K("55", 0x75, 0x55, 5, WchNone, 0x016D, 0x016C)); // U -> ŭ / Ŭ
            e.Add(K("49", 0x69, 0x49, 1)); // I
            e.Add(K("4F", 0x6F, 0x4F, 1)); // O
            e.Add(K("50", 0x70, 0x50, 1)); // P
            e.Add(K("DB", 0x5B, 0x7B, 0, 0x1B, 0x00AB, WchNone)); // [ { -> «
            e.Add(K("DD", 0x5D, 0x7D, 0, 0x1D, 0x00BB, WchNone)); // ] } -> »

            // Сярэдні літарны рад
            e.Add(K("41", 0x61, 0x41, 5, WchNone, 0x017A, 0x0179)); // A -> ź / Ź
            e.Add(K("53", 0x73, 0x53, 5, WchNone, 0x0161, 0x0160)); // S -> š / Š
            e.Add(K("44", 0x64, 0x44, 1)); // D
            e.Add(K("46", 0x66, 0x46, 1)); // F
            e.Add(K("47", 0x67, 0x47, 1)); // G
            e.Add(K("48", 0x68, 0x48, 1)); // H
            e.Add(K("4A", 0x6A, 0x4A, 1)); // J
            e.Add(K("4B", 0x6B, 0x4B, 1)); // K
            e.Add(K("4C", 0x6C, 0x4C, 5, WchNone, 0x0142, 0x0141)); // L -> ł / Ł
            e.Add(K("BA", 0x3B, 0x3A)); // ; :
            e.Add(K("DE", 0x27, 0x22, 0, WchNone, 0x2019, WchNone)); // ' " -> ’
            e.Add(K("C0", 0x60, 0x7E)); // ` ~
            e.Add(K("DC", 0x5C, 0x7C, 0, 0x1C)); // \ |

            // Ніжні літарны рад
            e.Add(K("5A", 0x7A, 0x5A, 5, WchNone, 0x017E, 0x017D)); // Z -> ž / Ž
            e.Add(K("58", 0x78, 0x58, 5, WchNone, 0x015B, 0x015A)); // X -> ś / Ś
            e.Add(K("43", 0x63, 0x43, 5, WchNone, 0x010D, 0x010C)); // C -> č / Č
            e.Add(K("56", 0x76, 0x56, 5, WchNone, 0x0107, 0x0106)); // V -> ć / Ć
            e.Add(K("42", 0x62, 0x42, 1)); // B
            e.Add(K("4E", 0x6E, 0x4E, 5, WchNone, 0x0144, 0x0143)); // N -> ń / Ń
            e.Add(K("4D", 0x6D, 0x4D, 1)); // M
            e.Add(K("BC", 0x2C, 0x3C)); // , <
            e.Add(K("BE", 0x2E, 0x3E)); // . >
            e.Add(K("BF", 0x2F, 0x3F)); // / ?

            // Прабел, ISO 102-я клавіша, Num Del
            e.Add(K("20", 0x20, 0x20, 0, 0x20)); // Space
            e.Add(K("E2", 0x5C, 0x7C, 0, 0x1C)); // OEM_102 \ |
            e.Add(K("6E", 0x2E, 0x2E)); // VK_DECIMAL
            return e;
        }

        private static string TextOf(int code)
        {
            if (code == WchNone) return "";
            return ((char)code).ToString();
        }

        private static string CodePointText(string text)
        {
            if (string.IsNullOrEmpty(text)) return "<none>";
            return "U+" + ((int)text[0]).ToString("X4");
        }

        private static void CheckTranslate(List<string> failures, ref int checks, IntPtr hkl, int vk, string vkHex, string caseName, bool ctrl, bool alt, bool shift, bool caps, int expectedCode)
        {
            string actual = Translate(hkl, vk, ctrl, alt, shift, caps);
            string expected = TextOf(expectedCode);
            checks++;
            if (!string.Equals(actual, expected, StringComparison.Ordinal))
            {
                failures.Add("VK=" + vkHex + " " + caseName + ": атрымана '" + actual + "' (" + CodePointText(actual) + "), чакалася '" + expected + "' (" + CodePointText(expected) + ")");
            }
        }

        public static void VerifyAll(Action<string> log)
        {
            byte[] x64 = GetEmbeddedX64();
            byte[] wow64 = GetEmbeddedWow64();
            if (PeMachine(x64) != 0x8664) throw new InvalidDataException("Убудаваная x64 DLL мае няправільную архітэктуру.");
            if (PeMachine(wow64) != 0x014C) throw new InvalidDataException("Убудаваная WOW64 DLL мае няправільную архітэктуру.");
            log("Убудаваныя рэсурсы: x64 " + x64.Length + " байт, WOW64 " + wow64.Length + " байт.");

            // 1. HKLM
            using (RegistryKey hklm = OpenHklm64())
            using (RegistryKey key = hklm.OpenSubKey(LayoutsSubKey + "\\" + Klid, false))
            {
                if (key == null)
                {
                    throw new InvalidOperationException("Не знойдзены ключ HKLM\\SYSTEM\\CurrentControlSet\\Control\\Keyboard Layouts\\" + Klid + ". Раскладка не ўстаноўленая.");
                }
                string file = GetString(key, "Layout File");
                string layoutId = GetString(key, "Layout Id");
                string layoutText = GetString(key, "Layout Text");
                string displayValue = GetString(key, "Layout Display Name");
                string languageRef = GetString(key, "Custom Language Display Name");
                if (!Same(file, DllName)) throw new InvalidOperationException("Layout File=\"" + file + "\", чакалася \"" + DllName + "\".");
                if (!Same(layoutId, LayoutId)) throw new InvalidOperationException("Layout Id=\"" + layoutId + "\", чакаўся \"" + LayoutId + "\".");
                if (layoutText != DisplayName) throw new InvalidOperationException("Layout Text=\"" + layoutText + "\", чакалася \"" + DisplayName + "\".");

                RegistryValueKind kind = key.GetValueKind("Layout Display Name");
                string resolvedName;
                if (kind == RegistryValueKind.String)
                {
                    resolvedName = displayValue;
                }
                else if (kind == RegistryValueKind.ExpandString)
                {
                    if (displayValue.StartsWith("@", StringComparison.Ordinal))
                    {
                        StringBuilder sbName = new StringBuilder(512);
                        int hrName = SHLoadIndirectString(displayValue, sbName, 512, IntPtr.Zero);
                        if (hrName != 0)
                        {
                            throw new InvalidOperationException("SHLoadIndirectString(\"" + displayValue + "\") вярнула памылку 0x" + hrName.ToString("X8") + ".");
                        }
                        resolvedName = sbName.ToString();
                    }
                    else
                    {
                        resolvedName = displayValue;
                    }
                }
                else
                {
                    throw new InvalidOperationException("Layout Display Name мае быць REG_SZ (або REG_EXPAND_SZ з радком назвы).");
                }
                if (resolvedName != DisplayName) throw new InvalidOperationException("Layout Display Name=\"" + resolvedName + "\", чакалася \"" + DisplayName + "\".");

                StringBuilder sb2 = new StringBuilder(512);
                int hr2 = SHLoadIndirectString(languageRef, sb2, 512, IntPtr.Zero);
                if (hr2 != 0 || sb2.ToString() != LanguageName)
                {
                    throw new InvalidOperationException("Custom Language Display Name рэзолвіцца ў \"" + sb2.ToString() + "\", чакалася \"" + LanguageName + "\".");
                }
                log("HKLM: " + Klid + " -> " + DllName + ", Layout Id=" + LayoutId + ", назва=\"" + resolvedName + "\", мова=\"" + sb2.ToString() + "\".");
            }

            // 2. Файлы. Дакладнае пабітавае супадзенне не патрабуецца (зборка можа адрознівацца
            //    толькі метаданымі/часам), але файлы мусяць існаваць, а іх паводзіны правяраюцца ніжэй.
            if (!File.Exists(System32Path)) throw new InvalidOperationException("Файл " + System32Path + " адсутнічае.");
            if (!File.Exists(SysWow64Path)) throw new InvalidOperationException("Файл " + SysWow64Path + " адсутнічае.");
            bool x64Match = FileMatches(System32Path, x64);
            bool wowMatch = FileMatches(SysWow64Path, wow64);
            if (x64Match && wowMatch)
            {
                log("Файлы System32\\" + DllName + " і SysWOW64\\" + DllName + " на месцы і супадаюць з убудаванымі.");
            }
            else
            {
                log("Файлы System32\\" + DllName + " і SysWOW64\\" + DllName + " на месцы (байты адрозніваюцца ад убудаванай зборкі — правяраем паводзіны праз ToUnicodeEx).");
            }

            // 3. HKCU
            string subKey;
            if (!HasUserProfileTip(out subKey)) throw new InvalidOperationException("У HKCU\\" + UserProfileSubKey + " няма запісу " + Tip + ".");
            string preloadDetail;
            if (!TryGetPreloadMatch(out preloadDetail)) throw new InvalidOperationException("У HKCU\\" + PreloadSubKey + " няма " + Klid + " (ні напрамую, ні праз Substitutes).");
            log("HKCU: профіль " + subKey + " -> " + Tip + "; Preload " + preloadDetail + ".");

            // 4. Жывая праверка праз ToUnicodeEx
            IntPtr hkl = LoadKeyboardLayoutW(Klid, KlfNotTellShell);
            if (hkl == IntPtr.Zero)
            {
                int err = Marshal.GetLastWin32Error();
                throw new InvalidOperationException("LoadKeyboardLayout(\"" + Klid + "\") вярнула NULL (Win32 error " + err + "). Паспрабуйце выйсці і ўвайсці ў сістэму.");
            }
            log("Раскладка загружаная: HKL 0x" + hkl.ToInt64().ToString("X") + ".");

            List<KeyExpectation> expected = GetExpectedLayout();
            List<string> failures = new List<string>();
            int checks = 0;
            for (int i = 0; i < expected.Count; i++)
            {
                KeyExpectation e = expected[i];
                int vk = Convert.ToInt32(e.Vk, 16);
                CheckTranslate(failures, ref checks, hkl, vk, e.Vk, "base", false, false, false, false, e.Base);
                CheckTranslate(failures, ref checks, hkl, vk, e.Vk, "Shift", false, false, true, false, e.Shift);
                CheckTranslate(failures, ref checks, hkl, vk, e.Vk, "AltGr", true, true, false, false, e.AltGr);
                CheckTranslate(failures, ref checks, hkl, vk, e.Vk, "AltGr+Shift", true, true, true, false, e.AltGrShift);
                if ((e.Attr & 4) != 0)
                {
                    CheckTranslate(failures, ref checks, hkl, vk, e.Vk, "AltGr+Caps", true, true, false, true, e.AltGrShift);
                    CheckTranslate(failures, ref checks, hkl, vk, e.Vk, "AltGr+Shift+Caps", true, true, true, true, e.AltGr);
                }
                if ((e.Attr & 1) != 0)
                {
                    CheckTranslate(failures, ref checks, hkl, vk, e.Vk, "Caps", false, false, false, true, e.Shift);
                    CheckTranslate(failures, ref checks, hkl, vk, e.Vk, "Shift+Caps", false, false, true, true, e.Base);
                }
            }
            if (failures.Count > 0)
            {
                throw new InvalidOperationException("Памылкі ToUnicodeEx: " + string.Join("; ", failures.ToArray()));
            }
            log("ToUnicodeEx: " + checks + " праверак пройдзена (базавыя, Shift, AltGr, AltGr+Shift, Caps Lock, усе 13 беларускіх сімвалаў і знакаў).");
        }

        private static string QuoteArgument(string value)
        {
            if (value == null) return "\"\"";
            return "\"" + value.Replace("\"", "\\\"") + "\"";
        }

        public static int RunElevatedMachineAction(bool install, Action<string> log)
        {
            string logFile = Path.Combine(Path.GetTempPath(), "BelLatSetup-" + Guid.NewGuid().ToString("N") + ".log");
            try
            {
                ProcessStartInfo psi = new ProcessStartInfo();
                psi.FileName = Assembly.GetExecutingAssembly().Location;
                psi.Arguments = (install ? "--machine-install " : "--machine-uninstall ") + QuoteArgument(logFile);
                psi.UseShellExecute = true;
                psi.Verb = "runas";
                psi.WindowStyle = ProcessWindowStyle.Hidden;
                Process proc = Process.Start(psi);
                if (proc == null)
                {
                    throw new InvalidOperationException("Не ўдалося запусціць працэс з правамі адміністратара.");
                }
                proc.WaitForExit();
                if (File.Exists(logFile))
                {
                    try
                    {
                        string[] lines = File.ReadAllLines(logFile, Encoding.UTF8);
                        for (int i = 0; i < lines.Length; i++)
                        {
                            string line = lines[i];
                            if (line.Length > 10 && line[2] == ':' && line[5] == ':')
                            {
                                int split = line.IndexOf("  ", StringComparison.Ordinal);
                                if (split >= 8) line = line.Substring(split + 2);
                            }
                            log(line);
                        }
                    }
                    catch
                    {
                        log("Не ўдалося прачытаць лог elevated-працэса (гэта не перашкаджае рабоце).");
                    }
                }
                return proc.ExitCode;
            }
            catch (Win32Exception ex)
            {
                if (ex.NativeErrorCode == ErrorCancelled)
                {
                    log("Запыт правоў адміністратара (UAC) адхілены карыстальнікам.");
                    return ErrorCancelled;
                }
                throw;
            }
            finally
            {
                try
                {
                    if (File.Exists(logFile)) File.Delete(logFile);
                }
                catch
                {
                }
            }
        }
    }
}
