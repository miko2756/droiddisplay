//! Control of the Virtual Display Driver's device node (`Root\MttVDD`): query, enable / disable,
//! and install / remove for the Windows installer.
//!
//! Disabling the device makes Windows drop the virtual monitor entirely (no phantom extra
//! screen); enabling it brings the monitor back with the layout Windows remembered. Changing the
//! device state needs administrator rights, so [`set_enabled`] re-launches
//! `usethatscreen-win vdd on|off` elevated (one UAC prompt) when the caller is not elevated.

use anyhow::{anyhow, bail, Context};
use std::ffi::c_void;
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};
use windows::core::{GUID, HSTRING, PCWSTR};
use windows::Win32::Devices::DeviceAndDriverInstallation::*;
use windows::Win32::Foundation::{CloseHandle, ERROR_CANCELLED, HANDLE, WAIT_OBJECT_0};
use windows::Win32::Security::{GetTokenInformation, TokenElevation, TOKEN_ELEVATION, TOKEN_QUERY};
use windows::Win32::System::Threading::{
    GetCurrentProcess, GetExitCodeProcess, OpenProcessToken, WaitForSingleObject,
};
use windows::Win32::UI::Shell::{ShellExecuteExW, SEE_MASK_NOCLOSEPROCESS, SHELLEXECUTEINFOW};
use windows::Win32::UI::WindowsAndMessaging::SW_HIDE;

/// Hardware id the driver's INF binds to (root-enumerated device).
pub const HARDWARE_ID: &str = r"Root\MttVDD";

/// `GUID_DEVCLASS_DISPLAY`
const DISPLAY_CLASS: GUID = GUID::from_u128(0x4d36e968_e325_11ce_bfc1_08002be10318);

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum VddState {
    /// No `Root\MttVDD` device exists.
    NotInstalled,
    /// The device is enabled (its monitor is offered to Windows).
    On,
    /// The device is disabled (no virtual monitor).
    Off,
    /// The device exists but reports a problem other than "disabled".
    Problem(u32),
}

impl std::fmt::Display for VddState {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            VddState::NotInstalled => write!(f, "not installed"),
            VddState::On => write!(f, "on"),
            VddState::Off => write!(f, "off"),
            VddState::Problem(p) => write!(f, "error (device problem code {p})"),
        }
    }
}

/// A SetupAPI device information set, destroyed on drop.
struct DevInfoSet(HDEVINFO);

impl Drop for DevInfoSet {
    fn drop(&mut self) {
        unsafe {
            let _ = SetupDiDestroyDeviceInfoList(self.0);
        }
    }
}

fn wide_z(s: &str) -> Vec<u16> {
    s.encode_utf16().chain(std::iter::once(0)).collect()
}

/// REG_MULTI_SZ bytes → strings.
fn multi_sz(bytes: &[u8]) -> Vec<String> {
    let units: Vec<u16> = bytes
        .chunks_exact(2)
        .map(|c| u16::from_le_bytes([c[0], c[1]]))
        .collect();
    units
        .split(|&c| c == 0)
        .filter(|s| !s.is_empty())
        .map(String::from_utf16_lossy)
        .collect()
}

fn hardware_ids(set: HDEVINFO, data: &SP_DEVINFO_DATA) -> Vec<String> {
    let mut buf = vec![0u8; 1024];
    let mut needed = 0u32;
    let ok = unsafe {
        SetupDiGetDeviceRegistryPropertyW(
            set,
            data,
            SPDRP_HARDWAREID,
            None,
            Some(&mut buf),
            Some(&mut needed),
        )
    };
    if ok.is_err() {
        if needed as usize > buf.len() {
            buf.resize(needed as usize, 0);
            if unsafe {
                SetupDiGetDeviceRegistryPropertyW(
                    set,
                    data,
                    SPDRP_HARDWAREID,
                    None,
                    Some(&mut buf),
                    None,
                )
            }
            .is_err()
            {
                return Vec::new();
            }
        } else {
            return Vec::new();
        }
    }
    multi_sz(&buf[..(needed as usize).min(buf.len())])
}

/// Display-class devices whose hardware ids include [`HARDWARE_ID`].
fn find_devices() -> anyhow::Result<(DevInfoSet, Vec<SP_DEVINFO_DATA>)> {
    let set = unsafe {
        SetupDiGetClassDevsW(Some(&DISPLAY_CLASS), PCWSTR::null(), None, DIGCF_PRESENT)
    }
    .context("SetupDiGetClassDevs")?;
    let set = DevInfoSet(set);
    let mut found = Vec::new();
    for index in 0.. {
        let mut data = SP_DEVINFO_DATA {
            cbSize: std::mem::size_of::<SP_DEVINFO_DATA>() as u32,
            ..Default::default()
        };
        if unsafe { SetupDiEnumDeviceInfo(set.0, index, &mut data) }.is_err() {
            break;
        }
        if hardware_ids(set.0, &data)
            .iter()
            .any(|id| id.eq_ignore_ascii_case(HARDWARE_ID))
        {
            found.push(data);
        }
    }
    Ok((set, found))
}

fn device_state(data: &SP_DEVINFO_DATA) -> VddState {
    let mut status = CM_DEVNODE_STATUS_FLAGS(0);
    let mut problem = CM_PROB(0);
    let cr = unsafe { CM_Get_DevNode_Status(&mut status, &mut problem, data.DevInst, 0) };
    if cr != CR_SUCCESS {
        return VddState::NotInstalled;
    }
    if status.0 & DN_HAS_PROBLEM.0 != 0 {
        if problem == CM_PROB_DISABLED {
            VddState::Off
        } else {
            VddState::Problem(problem.0)
        }
    } else {
        VddState::On
    }
}

/// The driver device's state. Needs no administrator rights.
pub fn status() -> VddState {
    match find_devices() {
        Ok((_set, devices)) => {
            let states: Vec<VddState> = devices.iter().map(device_state).collect();
            if states.contains(&VddState::On) {
                VddState::On
            } else {
                states.first().copied().unwrap_or(VddState::NotInstalled)
            }
        }
        Err(_) => VddState::NotInstalled,
    }
}

/// Whether this process runs elevated (administrator token).
pub fn is_elevated() -> bool {
    unsafe {
        let mut token = HANDLE::default();
        if OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &mut token).is_err() {
            return false;
        }
        let mut elevation = TOKEN_ELEVATION::default();
        let mut len = 0u32;
        let ok = GetTokenInformation(
            token,
            TokenElevation,
            Some(&mut elevation as *mut _ as *mut c_void),
            std::mem::size_of::<TOKEN_ELEVATION>() as u32,
            &mut len,
        )
        .is_ok();
        let _ = CloseHandle(token);
        ok && elevation.TokenIsElevated != 0
    }
}

fn change_state(set: HDEVINFO, data: &SP_DEVINFO_DATA, enable: bool) -> anyhow::Result<bool> {
    let params = SP_PROPCHANGE_PARAMS {
        ClassInstallHeader: SP_CLASSINSTALL_HEADER {
            cbSize: std::mem::size_of::<SP_CLASSINSTALL_HEADER>() as u32,
            InstallFunction: DIF_PROPERTYCHANGE,
        },
        StateChange: if enable { DICS_ENABLE } else { DICS_DISABLE },
        Scope: DICS_FLAG_GLOBAL,
        HwProfile: 0,
    };
    unsafe {
        SetupDiSetClassInstallParamsW(
            set,
            Some(data),
            Some(&params.ClassInstallHeader),
            std::mem::size_of::<SP_PROPCHANGE_PARAMS>() as u32,
        )
        .context("SetupDiSetClassInstallParams")?;
        SetupDiCallClassInstaller(DIF_PROPERTYCHANGE, set, Some(data)).with_context(|| {
            format!(
                "{} the virtual display device",
                if enable { "enabling" } else { "disabling" }
            )
        })?;
    }
    Ok(needs_restart(set, data))
}

fn needs_restart(set: HDEVINFO, data: &SP_DEVINFO_DATA) -> bool {
    let mut p = SP_DEVINSTALL_PARAMS_W {
        cbSize: std::mem::size_of::<SP_DEVINSTALL_PARAMS_W>() as u32,
        ..Default::default()
    };
    unsafe { SetupDiGetDeviceInstallParamsW(set, Some(data), &mut p) }.is_ok()
        && (p.Flags.0 & (DI_NEEDREBOOT.0 | DI_NEEDRESTART.0)) != 0
}

/// Enables or disables the device in this process. Needs administrator rights.
/// Returns whether Windows asks for a restart to finish the change.
pub fn set_enabled_direct(enable: bool) -> anyhow::Result<bool> {
    let (set, devices) = find_devices()?;
    if devices.is_empty() {
        bail!("the Virtual Display Driver is not installed");
    }
    let mut restart = false;
    for d in &devices {
        let want = if enable { VddState::On } else { VddState::Off };
        if device_state(d) != want {
            restart |= change_state(set.0, d, enable)?;
        }
    }
    Ok(restart)
}

/// Path of the command-line host next to the running executable.
fn cli_path() -> anyhow::Result<PathBuf> {
    let exe = std::env::current_exe().context("locating the running executable")?;
    let dir = exe.parent().ok_or_else(|| anyhow!("executable has no folder"))?;
    let cli = dir.join("usethatscreen-win.exe");
    if !cli.is_file() {
        bail!("{} not found", cli.display());
    }
    Ok(cli)
}

/// Runs `exe args` elevated (UAC prompt, hidden console) and returns its exit code.
pub fn run_elevated(exe: &Path, args: &str) -> anyhow::Result<u32> {
    let file = HSTRING::from(exe.as_os_str());
    let params = HSTRING::from(args);
    let verb = HSTRING::from("runas");
    let mut info = SHELLEXECUTEINFOW {
        cbSize: std::mem::size_of::<SHELLEXECUTEINFOW>() as u32,
        fMask: SEE_MASK_NOCLOSEPROCESS,
        lpVerb: PCWSTR(verb.as_ptr()),
        lpFile: PCWSTR(file.as_ptr()),
        lpParameters: PCWSTR(params.as_ptr()),
        nShow: SW_HIDE.0,
        ..Default::default()
    };
    unsafe {
        if let Err(e) = ShellExecuteExW(&mut info) {
            if e.code() == ERROR_CANCELLED.to_hresult() {
                bail!("administrator permission was declined");
            }
            return Err(e).context("starting the elevated helper");
        }
        if info.hProcess.is_invalid() {
            bail!("the elevated helper did not start");
        }
        let waited = WaitForSingleObject(info.hProcess, 60_000);
        let mut code = 1u32;
        let got = GetExitCodeProcess(info.hProcess, &mut code);
        let _ = CloseHandle(info.hProcess);
        if waited != WAIT_OBJECT_0 {
            bail!("the elevated helper did not finish in time");
        }
        got.context("reading the helper's exit code")?;
        Ok(code)
    }
}

/// Turns the virtual display on or off, prompting for administrator rights when needed.
/// Returns whether Windows needs a restart to finish the change.
pub fn set_enabled(enable: bool) -> anyhow::Result<bool> {
    match status() {
        VddState::NotInstalled => bail!("the Virtual Display Driver is not installed"),
        VddState::On if enable => return Ok(false),
        VddState::Off if !enable => return Ok(false),
        _ => {}
    }
    if is_elevated() {
        return set_enabled_direct(enable);
    }
    let code = run_elevated(&cli_path()?, if enable { "vdd on" } else { "vdd off" })?;
    match code {
        0 => Ok(false),
        3 => Ok(true),
        other => bail!(
            "could not turn the virtual display {} (helper exit code {other})",
            if enable { "on" } else { "off" }
        ),
    }
}

/// Waits until `cond` holds or `timeout` passes.
pub fn wait_for(timeout: Duration, mut cond: impl FnMut() -> bool) -> bool {
    let start = Instant::now();
    loop {
        if cond() {
            return true;
        }
        if start.elapsed() >= timeout {
            return false;
        }
        std::thread::sleep(Duration::from_millis(250));
    }
}

/// Creates the root device (if missing) and installs the driver from `inf`. Needs
/// administrator rights. Returns whether a restart is needed.
pub fn install(inf: &Path) -> anyhow::Result<bool> {
    let inf = std::fs::canonicalize(inf)
        .with_context(|| format!("driver file {}", inf.display()))?;
    // canonicalize gives a \\?\ path; SetupAPI wants a plain one.
    let inf_str = inf.to_string_lossy().trim_start_matches(r"\\?\").to_string();
    let (_existing, devices) = find_devices()?;
    if devices.is_empty() {
        unsafe {
            let set = DevInfoSet(
                SetupDiCreateDeviceInfoList(Some(&DISPLAY_CLASS), None)
                    .context("SetupDiCreateDeviceInfoList")?,
            );
            let mut data = SP_DEVINFO_DATA {
                cbSize: std::mem::size_of::<SP_DEVINFO_DATA>() as u32,
                ..Default::default()
            };
            let class_name = wide_z("Display");
            let desc = wide_z("Virtual Display Driver");
            SetupDiCreateDeviceInfoW(
                set.0,
                PCWSTR(class_name.as_ptr()),
                &DISPLAY_CLASS,
                PCWSTR(desc.as_ptr()),
                None,
                DICD_GENERATE_ID,
                Some(&mut data),
            )
            .context("SetupDiCreateDeviceInfo")?;
            // REG_MULTI_SZ: the id, then an empty string.
            let mut ids: Vec<u16> = HARDWARE_ID.encode_utf16().collect();
            ids.extend([0, 0]);
            let bytes = std::slice::from_raw_parts(ids.as_ptr() as *const u8, ids.len() * 2);
            SetupDiSetDeviceRegistryPropertyW(set.0, &mut data, SPDRP_HARDWAREID, Some(bytes))
                .context("setting the hardware id")?;
            SetupDiCallClassInstaller(DIF_REGISTERDEVICE, set.0, Some(&data))
                .context("registering the virtual display device")?;
        }
    }
    let hwid = HSTRING::from(HARDWARE_ID);
    let inf_h = HSTRING::from(inf_str.as_str());
    let mut reboot = windows::core::BOOL(0);
    unsafe {
        UpdateDriverForPlugAndPlayDevicesW(
            None,
            PCWSTR(hwid.as_ptr()),
            PCWSTR(inf_h.as_ptr()),
            INSTALLFLAG_FORCE,
            Some(&mut reboot),
        )
        .context("installing the Virtual Display Driver")?;
    }
    Ok(reboot.as_bool())
}

/// Removes every `Root\MttVDD` device node. Needs administrator rights. The driver package
/// itself stays in the driver store (the uninstaller deletes it with pnputil).
pub fn remove_devices() -> anyhow::Result<usize> {
    let (set, devices) = find_devices()?;
    for d in &devices {
        unsafe { SetupDiCallClassInstaller(DIF_REMOVE, set.0, Some(d)) }
            .context("removing the virtual display device")?;
    }
    Ok(devices.len())
}

/// Disables and re-enables the device so the driver reloads `vdd_settings.xml`.
pub fn restart_device() -> anyhow::Result<bool> {
    let (set, devices) = find_devices()?;
    let mut restart = false;
    for d in &devices {
        if device_state(d) == VddState::On {
            restart |= change_state(set.0, d, false)?;
            restart |= change_state(set.0, d, true)?;
        }
    }
    Ok(restart)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_multi_sz() {
        let mut units: Vec<u16> = "Root\\MttVDD".encode_utf16().collect();
        units.push(0);
        units.extend("MttVDD".encode_utf16());
        units.extend([0, 0]);
        let bytes: Vec<u8> = units.iter().flat_map(|u| u.to_le_bytes()).collect();
        assert_eq!(multi_sz(&bytes), vec!["Root\\MttVDD", "MttVDD"]);
    }
}
