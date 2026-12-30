# Беларуская лацінка «БЛР ЛАЦ» для Windows

Карыстальніцкая раскладка клавіятуры для Windows 10/11 x64 на аснове US QWERTY: усе беларускія літары і
тыпаграфічныя знакі ўводзяцца праз AltGr, мёртвых клавіш няма. У гэтым рэпазіторыі — толькі раскладка,
інсталятар і скрыпты яе зборкі.

## Што ўмее раскладка

Базавы ўзровень цалкам супадае са стандартнай US QWERTY: літары `a–z`, лічбы, знакі прыпынку, прабел,
Tab, Enter, Esc, F1–F24, NumPad і стрэлкі працуюць як звычайна. Дадатковая ISO-клавіша `OEM_102` ля
`Z` таксама дае `\` і `|`.

| Клавіша | AltGr | AltGr + Shift | Кадавыя пункты |
|---|---|---|---|
| `S` | `š` | `Š` | U+0161 / U+0160 |
| `X` | `ś` | `Ś` | U+015B / U+015A |
| `C` | `č` | `Č` | U+010D / U+010C |
| `V` | `ć` | `Ć` | U+0107 / U+0106 |
| `Z` | `ž` | `Ž` | U+017E / U+017D |
| `A` | `ź` | `Ź` | U+017A / U+0179 |
| `N` | `ń` | `Ń` | U+0144 / U+0143 |
| `L` | `ł` | `Ł` | U+0142 / U+0141 |
| `U` | `ŭ` | `Ŭ` | U+016D / U+016C |
| `'` (апостраф) | `’` | — | U+2019 |
| `[` | `«` | — | U+00AB |
| `]` | `»` | — | U+00BB |
| `-` (мінус) | `—` | — | U+2014 |

Усяго 13 дадатковых прызначэнняў. Caps Lock змяняе рэгістр літар, у тым ліку ў спалучэнні з AltGr.

Раскладка зарэгістраваная асобным ключом `a0000423` (`Layout Id 0A23`) і не змяняе стандартную
беларускую раскладку `00000423`. Яна дадаецца да мовы «Беларуская (Беларусь)» праз
`InstallLayoutOrTip("0423:a0000423", 0)` і ў спісе Win+Space паказваецца як **«БЛР ЛАЦ»**.

## Устаноўка

Гатовы файл — `BelarusianLatinKeyboard-Setup.exe` з раздзела
[Releases](https://github.com/Symevich/belarusian-latin-keyboard/releases/latest) або
`dist\BelarusianLatinKeyboard-Setup.exe` пасля зборкі.

1. Запусціце інсталятар і націсніце **«Усталяваць»**.
2. Пацвердзіце запыт UAC. Правы адміністратара патрэбныя толькі для запісу DLL у `System32` і `SysWOW64`
   і стварэння ключа ў `HKLM`. Прывязка да профілю карыстальніка выконваецца без павышэння правоў.
3. Пры першай устаноўцы карыстальніцкай раскладкі на Windows 11 абавязкова выйдзіце з уліковага запісу
   і ўвайдзіце зноў (або перазагрузіце ПК) **да першага пераключэння** на яе. Інакш Explorer можа
   завяршыцца з памылкай `0xc0000409` у `InputSwitch.dll`. Гэта вядомы баг Windows 11; простага
   перазапуску Explorer недастаткова.
4. Пасля ўваходу пераключыцеся праз **Win + Space** на «БЛР ЛАЦ» пад мовай «Беларуская (Беларусь)».
5. **«Праверыць»** правярае файлы, рэестр, прывязку і робіць 270 праверак `ToUnicodeEx`.
6. **«Выдаліць»** прыбірае ключ раскладкі, DLL і запісы профілю.

Каманды для скрыптоў:

```powershell
.\dist\BelarusianLatinKeyboard-Setup.exe /install /quiet
.\dist\BelarusianLatinKeyboard-Setup.exe /verify /quiet
.\dist\BelarusianLatinKeyboard-Setup.exe /uninstall /quiet
```

Коды выхаду `/quiet`: `0` — поспех, `1` — памылка, `2` — няправільныя параметры, `1223` — UAC
адхілены, `3010` — поспех і патрэбная перазагрузка. EXE не падпісаны лічбавым сертыфікатам, таму
SmartScreen можа папярэдзіць пра невядомага выдаўца. Праверыць цэласнасць можна па SHA-256 у
`dist\manifest.json` або `SHA256SUMS.txt` рэліза.

## Значок у трэі

Windows сам малюе сказ значока раскладкі з зашытых рэсурсаў `InputSwitch.dll`. Для карыстальніцкай
лацінкі сістэма паказвае верхні радок `БЛР` без ніжняга. Гэта не наладжваецца праз `.klc`, `Layout Text`
ці рэестр.

Эксперыментальны двухрадковы індыкатар (`БЛР / КІР`, `БЛР / ЛАЦ`) выключаны з саставу раскладкі,
інсталятара і рэлізаў. Ідэі па яго дапрацоўцы сабраныя ў [TODO.md](TODO.md).

## Зборка з зыходнікаў

Патрэбныя Windows 10/11 x64, PowerShell 5.1 і .NET Framework 4.x для `csc.exe`. MSKLC 1.4 не захоўваецца
ў рэпазіторы: `build.ps1` спампоўвае афіцыйны `MSKLC.exe` з сайта Microsoft, правярае SHA-256 і
распакоўвае яго ў `tools\msklc`.

```powershell
# KBD DLL для x64 і WOW64 -> build\x64, build\wow64
powershell -NoProfile -ExecutionPolicy Bypass -File .\build.ps1

# Праверка PE, табліц міні-моў і ўсіх мапінгаў
powershell -NoProfile -ExecutionPolicy Bypass -File .\verify.ps1 -BuildOnly

# Адзін EXE з убудаванымі DLL -> dist\BelarusianLatinKeyboard-Setup.exe
powershell -NoProfile -ExecutionPolicy Bypass -File .\build-installer.ps1 -SkipDllBuild

# Артыфакт для GitHub Release -> release\BelarusianLatinKeyboard-Setup-v2.1.0.exe
powershell -NoProfile -ExecutionPolicy Bypass -File .\package-release.ps1
```

Без `-SkipDllBuild` інсталятар перад зборкай сам выкліча `build.ps1`.

### PowerShell-скрыпты

```powershell
.\install.ps1                 # сабраць пры неабходнасці, зарэгістраваць у HKLM і профілі
.\install.ps1 -Rebuild        # прымусова перасабраць DLL
.\install.ps1 -NoUserBinding  # толькі машынная частка
.\uninstall.ps1               # прыбраць раскладку з профілю, HKLM і файлаў
.\verify.ps1 -InstalledOnly   # праверыць устаноўленую раскладку
```

`install.ps1` і `uninstall.ps1` самі запытваюць UAC для машыннай часткі. Калі файл DLL заняты
працэсам, яго выдаленне плануецца праз `MoveFileEx(..., MOVEFILE_DELAY_UNTIL_REBOOT)`.

## Структура

```text
src/kbdblat.klc        зыходнік раскладкі MSKLC (UTF-16 LE)
build/x64/             сабранная 64-бітная kbdblat.dll
build/wow64/           сабранная 32-бітная WOW64 kbdblat.dll
installer/             C#-інсталятар: логика, WinForms GUI, манифест, значок
common.ps1             агульныя канстанты і дапаможныя функцыі
build.ps1              зборка DLL праз партатыўны MSKLC
build-installer.ps1    зборка аднаго EXE з убудаванымі DLL
package-release.ps1    падрыхтоўка артыфакта GitHub Release
install.ps1            устаноўка праз PowerShell
uninstall.ps1          выдаленне праз PowerShell
verify.ps1             праверка DLL і ўстаноўленай раскладкі
TODO.md                спіс таго, што варта дарабіць
.github/workflows/     CI і зборка layout-only рэліза па тэгу
```

## Ліцэнзія

MIT, гл. [LICENSE](LICENSE). MSKLC 1.4 — прадукт Microsoft па яго ўласнай ліцэнзіі; у рэпазіторы
ёсць толькі спасылка і аўтаматычнае зацягванне падчас зборкі.
