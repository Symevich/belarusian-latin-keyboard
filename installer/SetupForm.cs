using System;
using System.Drawing;
using System.Windows.Forms;

namespace BelLatSetup
{
    public sealed class SetupForm : Form
    {
        private readonly string _autoAction;
        private bool _busy;
        private Label _statusLabel;
        private Label _detailLabel;
        private Panel _statusAccent;
        private TextBox _logBox;
        private Button _installButton;
        private Button _uninstallButton;
        private Button _verifyButton;
        private Button _closeButton;
        private SetupStatus _currentStatus;

        public SetupForm(string autoAction)
        {
            _autoAction = autoAction;
            BuildUi();
            RefreshStatus();
            Log("Інсталятар гатовы. " + (InstallerEngine.IsAdministrator() ? "Права адміністратара: ёсць." : "Права адміністратара: не (UAC будзе запытаны падчас устаноўкі або выдалення)."));
        }

        private void BuildUi()
        {
            Text = "БЛР ЛАЦ — устаноўка";
            Font = new Font("Segoe UI", 9.5F, FontStyle.Regular, GraphicsUnit.Point);
            AutoScaleDimensions = new SizeF(96F, 96F);
            AutoScaleMode = AutoScaleMode.Dpi;
            ClientSize = new Size(660, 510);
            FormBorderStyle = FormBorderStyle.FixedSingle;
            MaximizeBox = false;
            MinimizeBox = true;
            StartPosition = FormStartPosition.CenterScreen;
            BackColor = Color.White;

            Panel header = new Panel();
            header.Location = new Point(0, 0);
            header.Size = new Size(660, 86);
            header.BackColor = Color.FromArgb(30, 58, 95);

            Label title = new Label();
            title.Text = "БЛР ЛАЦ";
            title.Font = new Font("Segoe UI", 17F, FontStyle.Bold, GraphicsUnit.Point);
            title.ForeColor = Color.White;
            title.AutoSize = true;
            title.Location = new Point(22, 12);

            Label subtitle = new Label();
            subtitle.Text = "Беларуская лацінка  ·  Windows 10/11 x64  ·  AltGr  ·  KLID a0000423";
            subtitle.Font = new Font("Segoe UI", 9.5F, FontStyle.Regular, GraphicsUnit.Point);
            subtitle.ForeColor = Color.FromArgb(216, 228, 243);
            subtitle.AutoSize = true;
            subtitle.Location = new Point(24, 49);

            header.Controls.Add(title);
            header.Controls.Add(subtitle);

            Panel statusPanel = new Panel();
            statusPanel.Location = new Point(0, 86);
            statusPanel.Size = new Size(660, 112);
            statusPanel.BackColor = Color.FromArgb(244, 247, 251);

            _statusAccent = new Panel();
            _statusAccent.Location = new Point(0, 0);
            _statusAccent.Size = new Size(5, 112);
            _statusAccent.BackColor = Color.FromArgb(68, 84, 106);

            _statusLabel = new Label();
            _statusLabel.AutoSize = true;
            _statusLabel.Font = new Font("Segoe UI", 12.5F, FontStyle.Bold, GraphicsUnit.Point);
            _statusLabel.Location = new Point(22, 11);

            _detailLabel = new Label();
            _detailLabel.AutoSize = false;
            _detailLabel.Location = new Point(22, 40);
            _detailLabel.Size = new Size(616, 42);
            _detailLabel.Font = new Font("Segoe UI", 9.25F, FontStyle.Regular, GraphicsUnit.Point);
            _detailLabel.ForeColor = Color.FromArgb(45, 55, 70);
            _detailLabel.AutoEllipsis = true;

            Label mapping = new Label();
            mapping.AutoSize = false;
            mapping.Location = new Point(22, 86);
            mapping.Size = new Size(616, 18);
            mapping.Font = new Font("Segoe UI", 8.25F, FontStyle.Regular, GraphicsUnit.Point);
            mapping.ForeColor = Color.FromArgb(90, 107, 128);
            mapping.Text = "AltGr:  S š · X ś · C č · V ć · Z ž · A ź · N ń · L ł · U ŭ · ' ’ · [ « · ] » · - —";

            statusPanel.Controls.Add(_statusAccent);
            statusPanel.Controls.Add(_statusLabel);
            statusPanel.Controls.Add(_detailLabel);
            statusPanel.Controls.Add(mapping);

            Label logLabel = new Label();
            logLabel.AutoSize = true;
            logLabel.Location = new Point(22, 208);
            logLabel.Font = new Font("Segoe UI", 9F, FontStyle.Regular, GraphicsUnit.Point);
            logLabel.ForeColor = Color.FromArgb(68, 84, 106);
            logLabel.Text = "Журнал аперацый:";

            _logBox = new TextBox();
            _logBox.Location = new Point(22, 230);
            _logBox.Size = new Size(616, 202);
            _logBox.Anchor = AnchorStyles.Top | AnchorStyles.Bottom | AnchorStyles.Left | AnchorStyles.Right;
            _logBox.Multiline = true;
            _logBox.ReadOnly = true;
            _logBox.ScrollBars = ScrollBars.Vertical;
            _logBox.BackColor = Color.White;
            _logBox.BorderStyle = BorderStyle.FixedSingle;
            _logBox.Font = new Font("Consolas", 9F, FontStyle.Regular, GraphicsUnit.Point);
            _logBox.TabStop = false;

            _installButton = new Button();
            _installButton.Text = "Усталяваць";
            _installButton.Location = new Point(22, 446);
            _installButton.Size = new Size(140, 36);
            _installButton.Font = new Font("Segoe UI", 9.5F, FontStyle.Bold, GraphicsUnit.Point);
            _installButton.UseVisualStyleBackColor = true;
            _installButton.Click += delegate { PerformInstall(); };

            _uninstallButton = new Button();
            _uninstallButton.Text = "Выдаліць";
            _uninstallButton.Location = new Point(172, 446);
            _uninstallButton.Size = new Size(124, 36);
            _uninstallButton.UseVisualStyleBackColor = true;
            _uninstallButton.Click += delegate { PerformUninstall(); };

            _verifyButton = new Button();
            _verifyButton.Text = "Праверыць";
            _verifyButton.Location = new Point(306, 446);
            _verifyButton.Size = new Size(124, 36);
            _verifyButton.UseVisualStyleBackColor = true;
            _verifyButton.Click += delegate { PerformVerify(); };

            _closeButton = new Button();
            _closeButton.Text = "Закрыць";
            _closeButton.Location = new Point(530, 446);
            _closeButton.Size = new Size(108, 36);
            _closeButton.UseVisualStyleBackColor = true;
            _closeButton.Click += delegate { Close(); };

            Controls.Add(header);
            Controls.Add(statusPanel);
            Controls.Add(logLabel);
            Controls.Add(_logBox);
            Controls.Add(_installButton);
            Controls.Add(_uninstallButton);
            Controls.Add(_verifyButton);
            Controls.Add(_closeButton);

            AcceptButton = _installButton;
            CancelButton = _closeButton;
        }

        protected override void OnShown(EventArgs e)
        {
            base.OnShown(e);
            if (!string.IsNullOrEmpty(_autoAction))
            {
                BeginInvoke(new MethodInvoker(delegate { RunAutoAction(_autoAction); }));
            }
        }

        protected override void OnFormClosing(FormClosingEventArgs e)
        {
            if (_busy && e.CloseReason == CloseReason.UserClosing)
            {
                e.Cancel = true;
                return;
            }
            base.OnFormClosing(e);
        }

        private void RunAutoAction(string action)
        {
            if (action == "install") PerformInstall();
            else if (action == "uninstall") PerformUninstall();
            else if (action == "verify") PerformVerify();
        }

        private void ClearLog()
        {
            _logBox.Clear();
        }

        private void Log(string message)
        {
            if (_logBox == null) return;
            if (_logBox.TextLength > 60000) _logBox.Clear();
            _logBox.AppendText(DateTime.Now.ToString("HH:mm:ss") + "  " + message + Environment.NewLine);
            _logBox.SelectionStart = _logBox.TextLength;
            _logBox.ScrollToCaret();
        }

        private void BeginBusy(string statusText, Color color)
        {
            _busy = true;
            _installButton.Enabled = false;
            _uninstallButton.Enabled = false;
            _verifyButton.Enabled = false;
            _closeButton.Enabled = false;
            _statusLabel.Text = statusText;
            _statusLabel.ForeColor = color;
            _statusAccent.BackColor = color;
            _detailLabel.Text = "Калі ласка, пачакайце...";
            UseWaitCursor = true;
            Refresh();
        }

        private void EndBusy()
        {
            _busy = false;
            _closeButton.Enabled = true;
            UseWaitCursor = false;
            RefreshStatus();
        }

        private void RefreshStatus()
        {
            _currentStatus = InstallerEngine.GetStatus();
            Color color;
            string headline;
            switch (_currentStatus.State)
            {
                case SetupState.Installed:
                    color = Color.FromArgb(27, 127, 59);
                    headline = "Устаноўлена";
                    break;
                case SetupState.Partial:
                    color = Color.FromArgb(178, 106, 0);
                    headline = "Устаноўлена часткова";
                    break;
                case SetupState.Broken:
                    color = Color.FromArgb(179, 38, 30);
                    headline = "Патрабуе аднаўлення";
                    break;
                case SetupState.Conflict:
                    color = Color.FromArgb(179, 38, 30);
                    headline = "Канфлікт у рэестры";
                    break;
                default:
                    color = Color.FromArgb(68, 84, 106);
                    headline = "Не ўстаноўлена";
                    break;
            }
            _statusLabel.Text = headline;
            _statusLabel.ForeColor = color;
            _statusAccent.BackColor = color;
            _detailLabel.Text = _currentStatus.Detail ?? "";
            if (!_busy)
            {
                _installButton.Enabled = _currentStatus.CanInstall;
                _uninstallButton.Enabled = _currentStatus.CanUninstall;
                _verifyButton.Enabled = _currentStatus.CanVerify;
            }
        }

        private void PerformInstall()
        {
            if (_busy) return;
            ClearLog();
            Log("Пачатак устаноўкі раскладкі «БЛР ЛАЦ»...");
            SetupStatus before = InstallerEngine.GetStatus();
            bool labelOnlyUpdate = before.State == SetupState.Installed && before.OurKeyExists && before.FilesMatchEmbedded && before.UserBound;
            if (labelOnlyUpdate) Log("Раскладка ўжо ўсталяваная, DLL супадаюць — абнаўляем назву ў рэестры.");
            BeginBusy("Устаноўка...", Color.FromArgb(45, 108, 223));
            bool installed = false;
            try
            {
                if (InstallerEngine.IsAdministrator())
                {
                    Log("Права адміністратара ўжо ёсць — рэгіструем у сістэме...");
                    InstallerEngine.MachineInstall(Log);
                }
                else
                {
                    Log("Запыт правоў адміністратара (UAC) для рэгістрацыі DLL і HKLM...");
                    int code = InstallerEngine.RunElevatedMachineAction(true, Log);
                    if (code == 1223)
                    {
                        Log("Устаноўка скасаваная: запыт UAC адхілены.");
                        MessageBox.Show(this, "Устаноўка скасаваная: запыт правоў адміністратара (UAC) адхілены.", "Устаноўка скасаваная", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                        return;
                    }
                    if (code != 0)
                    {
                        throw new InvalidOperationException("Рэгістрацыя ў сістэме не ўдалася (код " + code + "). Падрабязнасці — у журнале.");
                    }
                }

                InstallerEngine.UserInstall(Log);
                Log("Гатова: раскладка ўсталяваная і прывязаная да мовы be-BY.");
                if (labelOnlyUpdate)
                {
                    Log("Файлы DLL не змяняліся, таму перазаходзіць у сістэму не патрэбна.");
                }
                else
                {
                    Log("ВАЖНА: перад першым пераключэннем выйдзіце і ўвайдзіце ў сістэму або перазагрузіце Windows (інакш Explorer на Windows 11 можа аварыйна завяршыцца).");
                }
                installed = true;
            }
            catch (Exception ex)
            {
                Log("ПАМЫЛКА: " + ex.Message);
                MessageBox.Show(this, "Не ўдалося ўсталяваць раскладку:\n\n" + ex.Message + "\n\nПадрабязнасці — у журнале.", "Памылка ўстаноўкі", MessageBoxButtons.OK, MessageBoxIcon.Error);
            }
            finally
            {
                EndBusy();
            }

            if (installed)
            {
                if (labelOnlyUpdate)
                {
                    MessageBox.Show(this,
                        "Назва раскладкі абноўленая: цяпер у Win+Space яна паказваецца як «БЛР ЛАЦ».\n\n" +
                        "Файлы DLL не змяняліся, таму перазаходзіць у сістэму не патрэбна. Калі Win+Space яшчэ паказвае старую назву — адкрыйце яго яшчэ раз або выйдзіце і ўвайдзіце ў сістэму.",
                        "Гатова", MessageBoxButtons.OK, MessageBoxIcon.Information);
                }
                else
                {
                    MessageBox.Show(this,
                        "Раскладка «БЛР ЛАЦ» (беларуская лацінка) усталяваная.\n\n" +
                        "ВАЖНА: перад першым пераключэннем новай раскладкі абавязкова выйдзіце і ўвайдзіце ў сістэму або перазагрузіце Windows.\n" +
                        "На Windows 11 спроба пераключыць толькі што ўсталяваную раскладку адразу прыводзіць да краху Explorer (вядомы баг InputSwitch.dll).\n\n" +
                        "Пасля ўваходу: Win + Space → «БЛР ЛАЦ» пад мовай «Беларуская (Беларусь)».",
                        "Гатова — патрэбны перазаход у сістэму", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                }
            }
        }

        private void PerformUninstall()
        {
            if (_busy) return;
            ClearLog();
            Log("Пачатак выдалення раскладкі «БЛР ЛАЦ»...");
            BeginBusy("Выдаленне...", Color.FromArgb(178, 106, 0));
            bool reboot = false;
            bool done = false;
            bool uacCancelled = false;
            try
            {
                InstallerEngine.UserUninstall(Log);
                if (InstallerEngine.IsAdministrator())
                {
                    InstallerEngine.MachineUninstall(Log, out reboot);
                }
                else
                {
                    Log("Запыт правоў адміністратара (UAC) для выдалення HKLM і DLL...");
                    int code = InstallerEngine.RunElevatedMachineAction(false, Log);
                    if (code == 1223)
                    {
                        uacCancelled = true;
                        Log("Профіль карыстальніка ачышчаны, але машынная частка не выдаленая: запыт UAC адхілены.");
                    }
                    else if (code == InstallerEngine.ExitRebootRequired)
                    {
                        reboot = true;
                    }
                    else if (code != 0)
                    {
                        throw new InvalidOperationException("Профіль карыстальніка ачышчаны, але выдаленне з сістэмы не ўдалося (код " + code + ").");
                    }
                }
                if (!uacCancelled)
                {
                    done = true;
                    Log(reboot ? "Гатова: раскладка выдаленая; DLL будзе выдаленая пасля перазагрузкі." : "Гатова: раскладка выдаленая поўнасцю.");
                }
            }
            catch (Exception ex)
            {
                Log("ПАМЫЛКА: " + ex.Message);
                MessageBox.Show(this, "Не ўдалося выдаліць раскладку:\n\n" + ex.Message + "\n\nПадрабязнасці — у журнале.", "Памылка выдалення", MessageBoxButtons.OK, MessageBoxIcon.Error);
            }
            finally
            {
                EndBusy();
            }

            if (uacCancelled)
            {
                MessageBox.Show(this,
                    "Профіль карыстальніка ачышчаны, але выдаленне з сістэмы было скасаванае (UAC адхілены).\n\nЗапусціце выдаленне яшчэ раз і пацвердзіце UAC.",
                    "Выдаленне не завершанае", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                return;
            }
            if (done)
            {
                if (reboot)
                {
                    MessageBox.Show(this,
                        "Раскладка выдаленая з рэестра і профілю.\n\nDLL была занятая працэсам, таму яе выдаленне запланаванае на наступную перазагрузку Windows. Перазагрузіце ПК, каб завяршыць выдаленне.",
                        "Патрэбна перазагрузка", MessageBoxButtons.OK, MessageBoxIcon.Information);
                }
                else
                {
                    MessageBox.Show(this,
                        "Раскладку «БЛР ЛАЦ» выдалена.\n\nСтандартная беларуская раскладка і іншыя мовы не закраналіся.",
                        "Гатова", MessageBoxButtons.OK, MessageBoxIcon.Information);
                }
            }
        }

        private void PerformVerify()
        {
            if (_busy) return;
            ClearLog();
            Log("Праверка ўстаноўленай раскладкі...");
            BeginBusy("Праверка...", Color.FromArgb(68, 84, 106));
            bool ok = false;
            try
            {
                InstallerEngine.VerifyAll(Log);
                Log("Усе праверкі пройдзены.");
                ok = true;
            }
            catch (Exception ex)
            {
                Log("ПАМЫЛКА ПРАВЕРКІ: " + ex.Message);
                MessageBox.Show(this, "Праверка не пройдзена:\n\n" + ex.Message + "\n\nПадрабязнасці — у журнале.", "Памылка праверкі", MessageBoxButtons.OK, MessageBoxIcon.Error);
            }
            finally
            {
                EndBusy();
            }
            if (ok)
            {
                MessageBox.Show(this,
                    "Праверка пройдзена.\n\nФайлы, рэестр, прывязка да be-BY і мапінг усіх 50 клавіш (270 праверак ToUnicodeEx) у норме.",
                    "Праверка", MessageBoxButtons.OK, MessageBoxIcon.Information);
            }
        }
    }
}
