# Uni-VPN (Frankfurt UAS) für macOS

Eine schlanke, native macOS-Menüleisten-App + CLI für das SSL-VPN der Frankfurt University of Applied Sciences (`vpngate.frankfurt-university.de/pub-all`) – basierend auf [OpenConnect](https://www.infradead.org/openconnect/).

Kein FortiClient, kein ständiges Passwort-Eintippen, 1 Klick zum Verbinden/Trennen und automatischer Reconnect bei Abbrüchen.

---

## Warum FortiClient auf macOS nervt

- **Ständiges Neueinloggen:** Das Uni-Gateway verbietet in FortiClient serverseitig sowohl *Passwort speichern* als auch *Auto-Reconnect* (`GotSettingsFromFGT = 1`) und lehnt Session-Resume ab (`reconnect-after-drop is not allowed`). Jeder kurze Netzwechsel, Sleep oder Timeout zwingt dich, das Passwort neu einzutippen.
- **Ressourcenfresser:** FortiClient schleppt eine komplette Electron-App samt ~8 Hintergrundprozessen (`fctctld`, `fctservctl2`, `FortiTray`, `FortiClientAgent`, PrivilegedHelper …) und ~250 MB RAM mit – selbst wenn das VPN gar nicht an ist.
- **Keine brauchbare CLI:** Die kostenlose macOS-Version von FortiClient bietet keine offizielle Kommandozeile zum Verbinden/Trennen – schlecht für Skripte, Workflows und Coding-Agents.
- **Kein sauberer Ersatz durch `openfortivpn`:** Auf neueren macOS-Versionen hängt `openfortivpn` häufig am veralteten `pppd`-Subsystem.

### Was `Uni-VPN` besser macht

| | FortiClient | Uni-VPN (dieses Projekt) |
| :--- | :--- | :--- |
| **Passwort beim Verbinden** | Jedes Mal neu eintippen | Einmalig beim ersten Login (`root`-only gespeichert) |
| **Bei kurzem Abbruch / Sleep** | Verbindung weg, neu einloggen | Watchdog verbindet automatisch nach 3 s neu |
| **Account-Lockout-Schutz** | – | Stoppt automatisch nach 2 schnellen Fehlversuchen (< 30 s) |
| **Ressourcen im Idle** | ~250 MB RAM, ~8 Prozesse | ~40 MB RAM, 0 % CPU, 0 Hintergrund-Subprozesse |
| **Terminal & KI-Agents** | Keine CLI | `uni-vpn up` / `down` / `status` / `restart` / `logs` |
| **Technik** | Proprietäre Electron-App | Native Swift-App + `openconnect --protocol=fortinet` (`utun`) |

---

## Installation

### Voraussetzungen

- macOS 13+ (Apple Silicon **und** Intel)
- [Homebrew](https://brew.sh) (für `openconnect`)

### Variante 1 (Empfohlen): Einzeiler im Terminal – ohne Gatekeeper-Warnung

Kompiliert die kleine Swift-App in ~10 Sekunden lokal direkt auf deinem Mac, installiert `openconnect` per Homebrew und startet `Uni-VPN` in der Menüleiste:

```bash
curl -fsSL https://raw.githubusercontent.com/Savo2610/fra-uas-vpn/main/install.sh | bash
```

### Variante 2: Fertiger macOS `.pkg`-Installer

1. Lade `Uni-VPN-1.0.0.pkg` aus den [**GitHub Releases**](https://github.com/Savo2610/fra-uas-vpn/releases/latest) herunter.
2. Falls `openconnect` noch nicht installiert ist: `brew install openconnect` (versucht der Installer bei vorhandenem Homebrew auch automatisch).
3. **Hinweis zu macOS Gatekeeper:** Da die App nicht mit einem kostenpflichtigen Apple-Developer-Zertifikat signiert ist, meldet macOS beim Doppelklick ggf. „nicht verifizierter Entwickler“. Lösung:
   - Rechtsklick auf die `.pkg`-Datei → **Öffnen** → **Öffnen** (oder Systemeinstellungen → *Datenschutz & Sicherheit* → *Dennoch öffnen*).

---

## Erster Login

Direkt nach der Installation erscheint das **Schild-Symbol** oben in der Menüleiste und öffnet beim ersten Start automatisch das Login-Fenster:

1. **Benutzername** eingeben (z. B. `uas0001234` – falls FortiClient noch installiert ist, wird dein Benutzername automatisch vorausgefüllt).
2. **Passwort** eingeben (Server ist bereits auf `https://vpngate.frankfurt-university.de/pub-all` voreingestellt).
3. Auf **Speichern & Verbinden** klicken und einmalig mit **Touch ID / Admin-Passwort** bestätigen.

Ab sofort:
- **Schild-Umriss:** Getrennt → 1 Klick auf **Verbinden**
- **Grünes Schild mit Haken:** Verbunden (zeigt IP & Laufzeit im Menü) → 1 Klick auf **Trennen** oder **Neu verbinden**
- Über **Zugangsdaten…** im Menü kannst du dein Passwort jederzeit aktualisieren (z. B. nach dem Semester-Passwortwechsel).
- **Bei Anmeldung starten** startet nur das Menüleisten-Icon – das VPN selbst bleibt beim Booten aus.

---

## Nutzung im Terminal & mit KI-Agents

Die App und das CLI teilen sich denselben Zustand – wenn ein Terminal-Befehl oder KI-Agent das VPN startet, springt das Menüleisten-Symbol innerhalb von 3 Sekunden automatisch auf grün.

```bash
uni-vpn up       # verbinden (Hintergrund + Auto-Reconnect)
uni-vpn status   # Status, utun-IP & Laufzeit (Exit 0 = verbunden)
uni-vpn down     # sauber trennen (DNS & Routen werden zurückgesetzt)
uni-vpn restart  # neu verbinden
uni-vpn logs     # gefilterte Logs (`uni-vpn logs raw` für Roh-Log)
```

**Tipp für Claude Code, Codex, Antigravity & Co.:** Einfach eine Zeile in `~/.claude/CLAUDE.md` oder `AGENTS.md` ergänzen:

```markdown
# Uni-VPN (Frankfurt UAS)
- Sobald das Uni-Netz benötigt wird (z. B. interne `frankfurt-university.de`-Dienste, Uni-GitLab, Uni-SSH): ohne Rückfrage `uni-vpn up` ausführen.
```

---

## Wie die Sicherheit funktioniert

- **Passwort nur für `root` lesbar:** Dein Uni-Passwort liegt unter `/etc/uni-vpn/password` (`root:wheel`, `chmod 600`). Weder normale Apps noch KI-Agents können es auslesen; es wird beim Verbinden direkt per `stdin` an `openconnect` übergeben (taucht nicht in `ps` oder Logs auf).
- **Eng begrenzte `sudoers`-Regel:** `/etc/sudoers.d/uni-vpn` erlaubt ohne Passwort ausschließlich das `root`-owned Skript `/usr/local/bin/uni-vpn` (`chmod 755`) – sonst nichts.
- **Lockout-Schutz:** Schlägt ein Login zweimal kurz hintereinander (< 30 s) fehl, bricht der Watchdog den Auto-Reconnect sofort ab, damit dein Uni-Account nach einer Passwortänderung nicht gesperrt wird.
- **Null Hintergrund-Polling per `sudo`:** Die Menüleisten-App prüft den Status rein über native macOS-Syscalls (`kill(pid, 0)` + `getifaddrs()`). `sudo` läuft nur beim aktiven Klick auf *Verbinden* / *Trennen*.

---

## FortiClient danach deinstallieren

Sobald `Uni-VPN` läuft, brauchst du FortiClient nicht mehr. Nutze zum sauberen Entfernen den mitgelieferten `/Applications/FortiClientUninstaller.app` (entfernt auch die Hintergrund-Daemons und die VPN-System-Extension).

## Deinstallation von Uni-VPN

```bash
curl -fsSL https://raw.githubusercontent.com/Savo2610/fra-uas-vpn/main/uninstall.sh | bash
```

---

## Hinweis & Lizenz

Inoffizielles Open-Source-Community-Projekt unter [MIT-Lizenz](LICENSE) – steht in keiner Verbindung zur Frankfurt University of Applied Sciences oder zu Fortinet. Nutzung auf eigene Verantwortung.
