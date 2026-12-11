# Log599
## Ham Radio Everyday Logger

A feature rich ham radio contact logging application built with Flutter. Runs on Windows, macOS, Linux, iOS and Android.

#### Download [the latest release](https://github.com/fiacobelli/qsolog/releases) for your platform.

The following video of a slightly outdated version (I called it QSOLog back then). shows what it can and can't do. You can also read below for a quick rundown of features.
<iframe width="560" height="315" src="https://www.youtube.com/embed/knDN0l0mU1E?si=j2J7Yt0FsQ7RxfTV" title="YouTube video player" frameborder="0" allow="accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture; web-share" referrerpolicy="strict-origin-when-cross-origin" allowfullscreen></iframe>

## What it is and what it is not
Log599 is an everyday, casual logging software for amateur radio. It looks good on your PC, Mac or Phone. It is mainly for activities of most hams. Hunting, QSOs, occasional activations, and casual contests where a contest logger is more overhead than help. That is, I did it for myself, thinking of what I do. If there's something else that you would like to see, let me know.

With Log599 you can:
- Enter regular QSOs
- Lookup people in QRZ
- Synch with your QRZ log (so that can be your master log)
- Activate POTA
- Hunt POTA
- Participate in short contests/games like SST, MST or CWT. More like this can be on the way (like SKCC or Nets).
- Export and import ADIF
- See a map of your QSOs and other useful stats
- Manage multiple Rigs/Power levels with and without CAT control
- **Tags**!!! You can tag your QSOs as anything you like. For example, with an antenna type, a specific trip, rig, setup, reception, etc.
- Powerful search: You can search for QSOs using keywords like "today" or "after:2026-06-20" and combine this with tag, callsign and qth searches too.
- Themes (for dark mode/high visibility, etc.)
- Enter QSOs from a paper log with a spreadsheet-like interface
- Share configurations among devices

---
## Screenshot
#### Sample screenshots
<table width="100%">
  <tr>
    <td width="50%" align="center">
      <img src="images/log599_main.png" width="300" alt="Main screen">
      <br>
      <sub><b>Caption 1:</b> Main Screen. Scrollable, Searchable.</sub>
    </td>
    <td width="50%" align="center">
      <img src="images/log599_main_log.png" width="300" alt="logging">
      <br>
      <sub><b>Caption 2:</b> Logging a regular QSO.</sub>
    </td>
  </tr>
    <tr>
    <td width="50%" align="center">
      <img src="images/log599_menu.png" width="300" alt="Menu">
      <br>
      <sub><b>Caption 1:</b> Menu to access additional functions and configuration.</sub>
    </td>
    <td width="50%" align="center">
      <img src="images/log599_map.png" width="300" alt="Map feature">
      <br>
      <sub><b>Caption 2:</b> Map of QSOs (sample feature).</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center">
      <img src="images/log599_pota_hunt.png" width="300" alt="Pota hunter">
      <br>
      <sub><b>Caption 1:</b>Quick POTA hunting session. Just tap log when QSOing.</sub>
    </td>
    <td width="50%" align="center">
      <img src="images/log599_quick_entry.png" width="300" alt="Description">
      <br>
      <sub><b>Caption 2:</b> If you had paper logs and want to transfer them fast</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center">
      <img src="images/log599_stats_1.png" width="300" alt="Description">
      <br>
      <sub><b>Caption 1:</b>Basic summary statistics.</sub>
    </td>
    <td width="50%" align="center">
      <img src="images/log599_stats_2.png" width="300" alt="Description">
      <br>
      <sub><b>Caption 2:</b>More stats if you scroll down</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center">
      <img src="images/log599_newrig.png" width="300" alt="Description">
      <br>
      <sub><b>Caption 1:</b>Add your rigs to select them later</sub>
    </td>
    <td width="50%" align="center">
      <img src="images/log599_rig_w_cat.png" width="300" alt="Description">
      <br>
      <sub><b>Caption 2:</b>Add CAT capabilities to some of them. (Need Hamlib installed)</sub>
    </td>
  </tr>
</table>



## QRZ Integration

### Callsign Lookup
- Requires a **QRZ XML Data subscription**
- Enter your QRZ username and password in Settings → QRZ
- Lookups trigger automatically as you type a callsign (3+ characters)
- Fills in name, QTH, grid square, country, state, and coordinates

### Logbook Upload
- Requires your **QRZ Logbook API key** (found in QRZ.com → Logbook → Settings → API)
- Enter this as the Password/API Key field in Settings → QRZ
- Select QSOs on the main screen, then tap the cloud upload icon, or tap Upload to QRZ from the toolbar

---

## CAT Control via Hamlib
- To control a rig using CAT you need to install Hamlib.
- For Windows, go to: https://github.com/Hamlib/Hamlib/releases/tag/4.7.2
- For MacOS, open the terminal and use `brew install hamlib` or `sudo port install hamlib`
- For Ubuntu, `sudo apt install libhamlib-utils libhamlib-dev`


73 DE Log599