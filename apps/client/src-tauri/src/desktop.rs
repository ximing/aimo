//! macOS-only bridge. The hosted site never gets a Tauri capability.
use super::{install_main_window, is_same_origin, shell_origin, show_main, MAIN_LABEL};
use std::{
    ffi::{c_char, CStr, CString},
    sync::{
        atomic::{AtomicUsize, Ordering},
        OnceLock,
    },
};
use tauri::{AppHandle, Manager, Url};

static APP: OnceLock<AppHandle> = OnceLock::new();
// Invalidate a pending close check when the user immediately reopens a window.
static VISIBILITY: AtomicUsize = AtomicUsize::new(0);

extern "C" {
    fn aimo_card_setup(
        origin: *const c_char,
        open: extern "C" fn(*const c_char, *const c_char),
    ) -> bool;
    fn aimo_card_watch(view: *mut std::ffi::c_void);
    fn aimo_card_visible() -> bool;
    fn aimo_card_toggle();
    fn aimo_card_compose();
}

fn allowed(origin: &Url) -> bool {
    origin.username().is_empty()
        && origin.password().is_none()
        && (origin.scheme() == "https"
            || (origin.scheme() == "http"
                && matches!(origin.host_str(), Some("127.0.0.1" | "localhost" | "[::1]"))))
}

pub fn setup(app: &AppHandle) -> bool {
    let Ok(url) = shell_origin(app) else {
        return false;
    };
    if !allowed(&url) {
        return false;
    }
    let Ok(origin) = CString::new(url.origin().ascii_serialization()) else {
        return false;
    };
    let _ = APP.set(app.clone());
    // Tauri setup runs on the AppKit thread. The bridge copies this URL synchronously.
    unsafe { aimo_card_setup(origin.as_ptr(), open) }
}

pub fn watch(window: &tauri::WebviewWindow) {
    // with_webview supplies a WKWebView on the UI thread. The panel only keeps a weak reference.
    let _ = window.with_webview(|view| unsafe { aimo_card_watch(view.inner()) });
}

pub fn menu(app: &AppHandle, compose: bool) {
    let _ = app.run_on_main_thread(move || {
        if APP.get().is_none() {
            return;
        }
        unsafe {
            if compose {
                aimo_card_compose()
            } else {
                aimo_card_toggle()
            }
        }
    });
}

fn memo_id(s: &str) -> bool {
    !s.is_empty()
        && s.len() <= 128
        && s.bytes()
            .all(|ch| ch.is_ascii_alphanumeric() || matches!(ch, b'_' | b'-'))
}

// Values are borrowed only for this native callback. Never interpolate raw server text into JS.
extern "C" fn open(action: *const c_char, id: *const c_char) {
    let Some(app) = APP.get() else { return };
    let Ok(origin) = shell_origin(app) else {
        return;
    };
    if action.is_null() {
        return;
    }
    let action = unsafe { CStr::from_ptr(action) }.to_bytes();
    let path = match action {
        b"login" => "/auth".to_owned(),
        b"open" if !id.is_null() => {
            let Ok(mid) = unsafe { CStr::from_ptr(id) }.to_str() else {
                return;
            };
            if !memo_id(mid) {
                return;
            }
            format!("/home?memo={mid}&view=card")
        }
        b"saved" => {
            if let Some(main) = app.get_webview_window(MAIN_LABEL) {
                if main
                    .url()
                    .is_ok_and(|u| is_same_origin(&u, &origin) && u.path() == "/home")
                {
                    let _ = main.eval("window.dispatchEvent(new Event('aimo:quick-saved'))");
                }
            }
            return;
        }
        _ => {
            show_main(app);
            return;
        }
    };
    if let Some(main) = app.get_webview_window(MAIN_LABEL) {
        if main.url().is_ok_and(|u| is_same_origin(&u, &origin)) {
            // A popstate navigation preserves an in-progress home editor.
            let _ = main.eval(format!(
                "history.pushState(null,'','{path}'); window.dispatchEvent(new PopStateEvent('popstate'))"
            ));
        }
        show_main(app);
    } else if let Ok(url) = origin.join(&path) {
        let _ = install_main_window(app, Some(url));
    }
}

pub fn reopening() {
    VISIBILITY.fetch_add(1, Ordering::Relaxed);
}

pub fn release_when_idle(app: &AppHandle) {
    if APP.get().is_none() || !unsafe { aimo_card_visible() } {
        return;
    }
    let Some(main) = app.get_webview_window(MAIN_LABEL) else {
        return;
    };
    let Ok(origin) = shell_origin(app) else {
        return;
    };
    let Ok(url) = main.url() else { return };
    if !is_same_origin(&url, &origin) || !matches!(url.path(), "/" | "/home") {
        return;
    }
    let generation = VISIBILITY.fetch_add(1, Ordering::Relaxed) + 1;
    let handle = app.clone();
    // Be conservative about older hosted versions, modals, file uploads and unsaved input.
    let _ = main.eval_with_callback(include_str!("can-release.js"), move |value| {
        if value != "true" || VISIBILITY.load(Ordering::Relaxed) != generation {
            return;
        }
        if let Some(window) = handle.get_webview_window(MAIN_LABEL) {
            if !window.is_visible().unwrap_or(true) && window.url().is_ok_and(|now| now == url) {
                let _ = window.destroy();
            }
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn only_allow_trusted_transport_and_safe_ids() {
        assert!(allowed(&Url::parse("https://aimo.plus").unwrap()));
        assert!(allowed(&Url::parse("http://localhost:5173").unwrap()));
        assert!(!allowed(&Url::parse("http://aimo.plus").unwrap()));
        assert!(!allowed(&Url::parse("https://me@aimo.plus").unwrap()));
        assert!(memo_id("m1234abcd"));
        for id in ["", "/foo", "a'b", "id&param", "x\n"] {
            assert!(!memo_id(id));
        }
    }
}
