# The Pi Zero 2 W with the HyperPixel 4 - setting it up

From flashing the card to fpcReader's first run, and what to send back.
Written 2026-12-09, before the Zero came (NOT YET TRIED: every step below
is what should happen, and the first run will say what does).

## 1. The card - Raspberry Pi Imager

- **Device:** Raspberry Pi Zero 2 W.
- **OS:** Raspberry Pi OS (other) > **Raspberry Pi OS Lite (64-bit)** -
  the Trixie one (Debian 13), as on the Pi 5.
  - 64-bit: fpcReader has no 32-bit build (not the 32-bit or Legacy
    entries).
  - Trixie, as the Pi 5: the binary built there runs here as it is,
    against the same libraries.
  - Lite: no desktop. The Zero has 512 MB, and fpcReader draws straight
    to the screen (SDL's KMS/DRM driver) without one.
- **Customisation** - matters most here: with no desktop, and the screen
  not set up until step 2, the Zero is reached over SSH at first:
  - the user `simon` and a password;
  - a hostname (below: `zero2w` - use the one chosen);
  - the Wi-Fi: **2.4 GHz** only (the Zero 2 W has no 5 GHz);
  - SSH on.

## 2. The screen - first boot, over SSH

From the Pi 5: `ssh simon@zero2w.local`

Add to the END of `/boot/firmware/config.txt`, under `[all]`, then
reboot (Pimoroni's own instructions for a recent Raspberry Pi OS: the
kernel's driver, this one line):

    dtoverlay=vc4-kms-dpi-hyperpixel4

and turn I2C off if it is on (`#dtparam=i2c_arm=on`: the HyperPixel
uses those pins). `sudo nano /boot/firmware/config.txt`, then
`sudo reboot`.

- That is the RECTANGULAR board's overlay (the square one's is
  `...hyperpixel4sq`).
- NOT Pimoroni's old install script (`hyperpixel4-legacy`): that is for
  systems before Bullseye.
- The overlay is left unturned. The panel is 480x800 upright, so the
  console's text shows sideways - expected, nothing to fix: fpcReader
  turns its own drawing (step 5).

## 3. The libraries and the groups

    sudo apt update
    sudo apt install libsdl2-2.0-0 libsdl2-ttf-2.0-0 libsdl2-image-2.0-0 libmpv2 fonts-dejavu-core fonts-dejavu-extra
    sudo usermod -aG video,input,render simon

Then log out and in again (the screen, the touch panel and the GPU need
those groups; the first user may have them already - `groups` says).

The backlight belongs to root; so the reader can put it out when idle
(the log says so when it cannot):

    echo 'SUBSYSTEM=="backlight", RUN+="/bin/chgrp video /sys%p/brightness", RUN+="/bin/chmod g+w /sys%p/brightness"' | sudo tee /etc/udev/rules.d/90-backlight.rules
    sudo reboot

## 4. fpcReader - built on the Pi 5, copied

On the Pi 5 (after applying the latest zip and `./build.sh`):

    ssh simon@zero2w.local mkdir -p fpcReader Documents/EpubUnum/Books
    scp /home/simon/src/fpcReader/build/fpcReader simon@zero2w.local:fpcReader/

Books: either copy some into `~/Documents/EpubUnum/Books` on the Zero
(its Downloaded library), e.g.

    scp /path/to/book.epub simon@zero2w.local:Documents/EpubUnum/Books/

or none, and use **Private**: the Pi 5's bookmanagerd streams them over
the Wi-Fi (pair from the Zero's library: Select library > Private - by
link.epubunum.com, or by the code bookmanagerd's admin program shows).

FileZilla on the Pi 5 does the same by drag and drop (the owner 15:22):
host `sftp://zero2w.local`, user `simon`, his password, port 22. The
reader goes to `/home/simon/fpcReader`, books to
`/home/simon/Documents/EpubUnum/Books`, the grabs come from
`/home/simon/fpcReader/logs`. A NEW file sent by FileZilla may arrive
without its "may be run" bit (scp keeps it): if `./fpcReader` says
"Permission denied", `chmod +x ~/fpcReader/fpcReader` on the Zero, or
right-click > File permissions > 755 in FileZilla.

## 5. The first run

On the Zero (over SSH is fine - it draws on the HyperPixel, not in the
SSH window):

    cd ~/fpcReader
    ./fpcReader --rotate 90

Upside down? `--rotate 270`. Once right, keep it in
`~/.config/fpcreader/fpcreader.ini`:

    [screen]
    rotate=90

(the touches are turned with it: `touchrotate=same`). Quit: Exit in the
library's menu (the three lines at its top left), or Ctrl+C in the SSH
window.

## 5a. A picture of the screen, without touching it

From 0.0.23. With fpcReader running on the Zero, from the Pi 5:

    ssh simon@zero2w.local pkill -USR1 -x fpcReader
    scp 'simon@zero2w.local:fpcReader/logs/screen-*.png' .

Each grab is a PNG of the screen the right way up (800x480), named by
the time, in the log's folder; the log says `grab: ...`. NOT with a
build before 0.0.23: to those the signal means "stop".

## 6. What to send back

The log, `~/fpcReader/logs/fpcReader.log` - its first line (the build)
and these:

- `window: ... video driver KMSDRM` - the screen found;
- `touch: N touch device(s)` - the touch panel found (0: not, or the
  input group missing);
- `backlight: /sys/class/backlight/...` - or why not;
- `size: ... turned N` - the rotation.

And how it felt: whether a tap lands where the finger is (else
`touchrotate`), whether the menus and the text are legible at arm's
length, how quickly pages turn and a long chapter opens.

## 7. Sound

No audio HAT: the HyperPixel takes the GPIO. So:

Without one of them the log says `ao/alsa: Playback open error`,
`Could not open/initialize audio device -> no sound` (seen 15:12 - the
only output is the mini HDMI's, with nothing plugged in). The book
still opens and its words are lit as they would be read.

- a **USB sound dongle** on the Zero's one USB port (ALSA - nothing to
  set up), or
- **Bluetooth**, which on Lite wants PipeWire:

      sudo apt install pipewire pipewire-pulse wireplumber libspa-0.2-bluetooth

  then `bluetoothctl`: `scan on`, then `pair`, `trust` and `connect`
  with the headphones' address. The Zero 2 W's Wi-Fi and Bluetooth share
  one 2.4 GHz radio: streaming a book from Private while playing over
  Bluetooth is the hardest case for it.

## 7a. Wi-Fi power saving

The log once said a BookManager "is gone", then found it again a moment
later (15:10, the Pi 5 - while Private's books were being read). The
Zero's Wi-Fi saves power by sleeping between beacons, and can miss the
announcements BookManagers broadcast. If that keeps happening, turn its
power saving off (NetworkManager, Trixie):

    printf '[connection]\nwifi.powersave = 2\n' | sudo tee /etc/NetworkManager/conf.d/wifi-powersave-off.conf
    sudo systemctl restart NetworkManager

(More current used; NOT YET TRIED - a guess at the cause.)

## 8. Known

- The HyperPixel's backlight stays on after the Pi shuts down (Pimoroni:
  unplug it then).
- Not known until it runs: whether SDL finds the Goodix touch panel,
  whether the touches land where drawn, the backlight's sysfs name and
  whether the udev rule takes, the speed of the turned drawing on the
  Zero's GPU, a long chapter's layout time in 512 MB, sound on Lite.
