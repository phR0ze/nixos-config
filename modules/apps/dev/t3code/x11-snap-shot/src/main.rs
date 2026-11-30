//! X11 window capture helper for T3 Code SnapShots
//!
//! Upstream only ships SnapShots helpers for Wayland desktops (KDE, Hyprland, GNOME, Niri). This
//! helper gives the desktop app the three things it needs on an X11 session such as XFCE, where
//! the app otherwise reports "X11 capture is not supported":
//!
//! - `active`: print the focused window as JSON (`null` when there is none)
//! - `capture <window-id> <out.png>`: write the window's current on-screen pixels to a PNG and
//!   print `{"width":..,"height":..}`
//! - `watch-pair <shift|control|alt|meta>`: print `ready`, then `trigger` every time the left and
//!   right keys of that modifier are held together with nothing else, until stdout closes
//!
//! Errors go to stderr with a non-zero exit code.
//---------------------------------------------------------------------------------------------------
use std::collections::HashSet;
use std::io::{self, BufWriter, Write};
use std::process::ExitCode;
use std::thread;
use std::time::Duration;

use serde::Serialize;
use x11rb::connection::Connection;
use x11rb::protocol::xproto::{
    Atom, AtomEnum, ConnectionExt, ImageFormat, ImageOrder, Keycode, Window,
};
use x11rb::rust_connection::RustConnection;

type Error = Box<dyn std::error::Error>;
type Result<T> = std::result::Result<T, Error>;

const MAX_TITLE_BYTES: u32 = 4 * 1024;
const PAIR_POLL_INTERVAL: Duration = Duration::from_millis(50);

#[derive(Serialize)]
struct Bounds {
    x: i32,
    y: i32,
    width: u32,
    height: u32,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct ActiveWindow {
    id: u32,
    title: String,
    app_name: String,
    app_identifier: String,
    process_id: u32,
    bounds: Bounds,
}

struct X11 {
    conn: RustConnection,
    screen: usize,
}

impl X11 {
    fn connect() -> Result<Self> {
        let (conn, screen) = x11rb::connect(None)
            .map_err(|error| format!("Couldn't connect to the X server: {error}"))?;
        Ok(Self { conn, screen })
    }

    fn root(&self) -> Window {
        self.conn.setup().roots[self.screen].root
    }

    fn atom(&self, name: &str) -> Result<Atom> {
        Ok(self.conn.intern_atom(false, name.as_bytes())?.reply()?.atom)
    }

    fn property(&self, window: Window, property: Atom, kind: Atom, max_bytes: u32) -> Result<Vec<u8>> {
        let reply = self
            .conn
            .get_property(false, window, property, kind, 0, max_bytes.div_ceil(4))?
            .reply()?;
        Ok(reply.value)
    }

    fn cardinal(&self, window: Window, property: Atom, kind: Atom) -> Result<Option<u32>> {
        let reply = self.conn.get_property(false, window, property, kind, 0, 1)?.reply()?;
        Ok(reply.value32().and_then(|mut values| values.next()))
    }

    fn active_window(&self) -> Result<Option<Window>> {
        let net_active = self.atom("_NET_ACTIVE_WINDOW")?;
        let window = self.cardinal(self.root(), net_active, AtomEnum::WINDOW.into())?;
        Ok(window.filter(|&window| window != 0))
    }

    fn title(&self, window: Window) -> Result<String> {
        let net_wm_name = self.atom("_NET_WM_NAME")?;
        let utf8 = self.atom("UTF8_STRING")?;
        let title = self.property(window, net_wm_name, utf8, MAX_TITLE_BYTES)?;
        let title = if title.is_empty() {
            // Legacy WM_NAME is Latin-1 (or COMPOUND_TEXT); ASCII is the common case
            self.property(window, AtomEnum::WM_NAME.into(), AtomEnum::ANY.into(), MAX_TITLE_BYTES)?
        } else {
            title
        };
        Ok(String::from_utf8_lossy(&title).trim_end_matches('\0').to_string())
    }

    /// WM_CLASS is "instance\0class\0"
    fn class(&self, window: Window) -> Result<(String, String)> {
        let value = self.property(window, AtomEnum::WM_CLASS.into(), AtomEnum::STRING.into(), 1024)?;
        let mut parts = value
            .split(|&byte| byte == 0)
            .map(|part| String::from_utf8_lossy(part).to_string());
        let instance = parts.next().unwrap_or_default();
        let class = parts.next().unwrap_or_default();
        Ok((instance, class))
    }

    /// Window contents (no window manager frame) in root coordinates
    fn bounds(&self, window: Window) -> Result<Bounds> {
        let geometry = self.conn.get_geometry(window)?.reply()?;
        let origin = self.conn.translate_coordinates(window, self.root(), 0, 0)?.reply()?;
        Ok(Bounds {
            x: origin.dst_x.into(),
            y: origin.dst_y.into(),
            width: geometry.width.into(),
            height: geometry.height.into(),
        })
    }

    fn describe(&self, window: Window) -> Result<ActiveWindow> {
        let (instance, class) = self.class(window)?;
        let pid_atom = self.atom("_NET_WM_PID")?;
        let process_id = self.cardinal(window, pid_atom, AtomEnum::CARDINAL.into())?.unwrap_or(0);
        Ok(ActiveWindow {
            id: window,
            title: self.title(window)?,
            app_name: if class.is_empty() { instance.clone() } else { class },
            app_identifier: instance,
            process_id,
            bounds: self.bounds(window)?,
        })
    }

    /// Read the window's on-screen area from the root window, so the result matches what the user
    /// sees (including compositing) and works for any window type.
    fn capture(&self, window: Window) -> Result<(u32, u32, Vec<u8>)> {
        let setup = self.conn.setup();
        let screen = &setup.roots[self.screen];
        let bounds = self.bounds(window)?;
        let left = bounds.x.max(0);
        let top = bounds.y.max(0);
        let right = (bounds.x + bounds.width as i32).min(screen.width_in_pixels.into());
        let bottom = (bounds.y + bounds.height as i32).min(screen.height_in_pixels.into());
        if right <= left || bottom <= top {
            return Err("The window is not visible on screen.".into());
        }
        let (width, height) = ((right - left) as u16, (bottom - top) as u16);
        let image = self
            .conn
            .get_image(ImageFormat::Z_PIXMAP, screen.root, left as i16, top as i16, width, height, !0)?
            .reply()?;

        let visual = screen
            .allowed_depths
            .iter()
            .flat_map(|depth| depth.visuals.iter())
            .find(|visual| visual.visual_id == image.visual)
            .ok_or("The root window's visual is unknown.")?;
        let format = setup
            .pixmap_formats
            .iter()
            .find(|format| format.depth == image.depth)
            .ok_or("The root window's pixel format is unknown.")?;
        let bytes_per_pixel = usize::from(format.bits_per_pixel / 8);
        if !matches!(bytes_per_pixel, 3 | 4) {
            return Err(format!("Unsupported {}-bit X11 pixel format.", format.bits_per_pixel).into());
        }
        let pad = usize::from(format.scanline_pad);
        let stride = (usize::from(width) * usize::from(format.bits_per_pixel)).div_ceil(pad) * pad / 8;
        let msb_first = setup.image_byte_order == ImageOrder::MSB_FIRST;
        let channel = |pixel: u32, mask: u32| -> u8 {
            if mask == 0 {
                return 0;
            }
            let value = (pixel & mask) >> mask.trailing_zeros();
            let max = mask >> mask.trailing_zeros();
            ((value * 255 + max / 2) / max) as u8
        };

        let mut rgb = Vec::with_capacity(usize::from(width) * usize::from(height) * 3);
        for row in 0..usize::from(height) {
            let line = image
                .data
                .get(row * stride..row * stride + usize::from(width) * bytes_per_pixel)
                .ok_or("The X server returned a truncated image.")?;
            for bytes in line.chunks_exact(bytes_per_pixel) {
                let pixel = match (bytes_per_pixel, msb_first) {
                    (4, false) => u32::from_le_bytes([bytes[0], bytes[1], bytes[2], bytes[3]]),
                    (4, true) => u32::from_be_bytes([bytes[0], bytes[1], bytes[2], bytes[3]]),
                    (_, false) => u32::from_le_bytes([bytes[0], bytes[1], bytes[2], 0]),
                    (_, true) => u32::from_be_bytes([0, bytes[0], bytes[1], bytes[2]]),
                };
                rgb.push(channel(pixel, visual.red_mask));
                rgb.push(channel(pixel, visual.green_mask));
                rgb.push(channel(pixel, visual.blue_mask));
            }
        }
        Ok((width.into(), height.into(), rgb))
    }

    /// Keycodes producing any of `keysyms` in the current keyboard mapping
    fn keycodes(&self, keysyms: &[u32]) -> Result<HashSet<Keycode>> {
        let setup = self.conn.setup();
        let (min, max) = (setup.min_keycode, setup.max_keycode);
        let mapping = self.conn.get_keyboard_mapping(min, max - min + 1)?.reply()?;
        let per_keycode = usize::from(mapping.keysyms_per_keycode);
        Ok(mapping
            .keysyms
            .chunks(per_keycode.max(1))
            .enumerate()
            .filter(|(_, syms)| syms.iter().any(|sym| keysyms.contains(sym)))
            .map(|(index, _)| min + index as u8)
            .collect())
    }

    fn pressed(&self) -> Result<HashSet<Keycode>> {
        let keys = self.conn.query_keymap()?.reply()?.keys;
        Ok((0..=255u8)
            .filter(|&code| keys[usize::from(code / 8)] & (1 << (code % 8)) != 0)
            .collect())
    }
}

/// Left and right keysyms for each SnapShots modifier pair
fn pair_keysyms(modifier: &str) -> Option<(&'static [u32], &'static [u32])> {
    match modifier {
        "shift" => Some((&[0xffe1], &[0xffe2])),
        "control" => Some((&[0xffe3], &[0xffe4])),
        // Many layouts map right Alt to AltGr (ISO_Level3_Shift)
        "alt" => Some((&[0xffe9], &[0xffea, 0xfe03])),
        "meta" => Some((&[0xffeb, 0xffe7], &[0xffec, 0xffe8])),
        _ => None,
    }
}

fn watch_pair(x11: &X11, modifier: &str) -> Result<()> {
    let (left_syms, right_syms) = pair_keysyms(modifier).ok_or("Unknown modifier.")?;
    let left = x11.keycodes(left_syms)?;
    let right = x11.keycodes(right_syms)?;
    if left.is_empty() || right.is_empty() {
        return Err("This keyboard layout has no left and right key for that modifier.".into());
    }
    let mut stdout = io::stdout().lock();
    writeln!(stdout, "ready")?;
    stdout.flush()?;

    // Trigger on the transition into "both held, nothing else", then re-arm once either is released
    let parent = std::os::unix::process::parent_id();
    let mut armed = true;
    loop {
        thread::sleep(PAIR_POLL_INTERVAL);
        // Being re-parented means the app died without stopping us
        if std::os::unix::process::parent_id() != parent {
            return Ok(());
        }
        let pressed = x11.pressed()?;
        let left_down = pressed.iter().any(|code| left.contains(code));
        let right_down = pressed.iter().any(|code| right.contains(code));
        if !(left_down && right_down) {
            armed = true;
            continue;
        }
        let only_pair = pressed.iter().all(|code| left.contains(code) || right.contains(code));
        if armed && only_pair {
            armed = false;
            // A closed pipe means the app stopped listening
            writeln!(stdout, "trigger")?;
            stdout.flush()?;
        } else if !only_pair {
            armed = false;
        }
    }
}

fn run(args: &[String]) -> Result<()> {
    let x11 = X11::connect()?;
    match args {
        [command] if command == "active" => {
            let window = match x11.active_window()? {
                Some(window) => Some(x11.describe(window)?),
                None => None,
            };
            println!("{}", serde_json::to_string(&window)?);
        }
        [command, id, output] if command == "capture" => {
            let window: Window = id.parse().map_err(|_| "Invalid window id.")?;
            let (width, height, rgb) = x11.capture(window)?;
            let file = std::fs::File::create(output)?;
            let mut encoder = png::Encoder::new(BufWriter::new(file), width, height);
            encoder.set_color(png::ColorType::Rgb);
            encoder.set_depth(png::BitDepth::Eight);
            encoder.write_header()?.write_image_data(&rgb)?;
            println!("{}", serde_json::json!({ "width": width, "height": height }));
        }
        [command, modifier] if command == "watch-pair" => watch_pair(&x11, modifier)?,
        _ => {
            return Err("usage: t3-x11-snap-shot active | capture <window-id> <out.png> | watch-pair <shift|control|alt|meta>".into())
        }
    }
    Ok(())
}

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    match run(&args) {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            eprintln!("{error}");
            ExitCode::FAILURE
        }
    }
}
