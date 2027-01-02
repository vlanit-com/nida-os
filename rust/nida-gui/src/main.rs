//! Локальный сервер GUI установщика. Слушает только 127.0.0.1, собирает
//! настройки в `install-config.json`, пишет `gui-done` и выходит. Этапы
//! установки запускает `nida-installer`.

mod app;
mod http;
mod render;
mod yaml;

use app::{App, Mode, Res};
use http::Response;
use std::net::{Ipv4Addr, TcpListener, TcpStream};
use std::path::Path;
use std::process::ExitCode;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::Duration;

const IO_LIMIT: Duration = Duration::from_secs(10);
const MAX_CONN: usize = 32;

fn serve(mut s: TcpStream, app: &Mutex<App>) {
    let resp = match http::read_request(&mut s, IO_LIMIT) {
        Ok(req) => {
            let mut guard = app.lock().unwrap_or_else(|e| e.into_inner());
            let was_started = guard.started;
            let resp = guard
                .handle(&req.method, &req.path, &req.body)
                .unwrap_or_else(|e| {
                    eprintln!("[gui] {e}");
                    Response::error(500)
                });
            if guard.started && !was_started {
                // Пауза, чтобы launch-gui.sh увидел gui-done раньше выхода сервера.
                thread::spawn(|| {
                    thread::sleep(Duration::from_millis(500));
                    std::process::exit(0);
                });
            }
            // Путь и тело в журнал не пишутся: в них могут быть секреты.
            eprintln!("[gui] {} {}", req.method, resp.status);
            resp
        }
        Err(Some(code)) => {
            eprintln!("[gui] bad request {code}");
            Response::error(code)
        }
        Err(None) => return,
    };
    let _ = http::write_response(&mut s, &resp, IO_LIMIT);
}

fn run() -> Res<()> {
    let args: Vec<String> = std::env::args().skip(1).collect();
    match args.as_slice() {
        [] => {}
        [cmd, file] if cmd == "yaml" => {
            println!("{}", app::load_yaml(Path::new(file))?);
            return Ok(());
        }
        _ => return Err("usage: nida-gui [yaml FILE]".into()),
    }
    let port: u16 = app::env("NIDA_GUI_PORT")
        .map_or(Ok(8765), |p| p.trim().parse())
        .map_err(|_| "invalid NIDA_GUI_PORT")?;
    let mut app = App::from_env()?;
    let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, port))
        .map_err(|e| format!("127.0.0.1:{port}: {e}"))?;
    app.start()?;
    let mode = match app.mode {
        Mode::Collect => "collect",
        Mode::Progress => "progress",
        Mode::Finish => "finish",
    };
    println!(
        "[gui] http://127.0.0.1:{port}/ mode={mode} brand={} lang={} screens={}",
        app.brand_name,
        app.lang,
        app.collect().join(",")
    );

    let app = Arc::new(Mutex::new(app));
    let active = Arc::new(AtomicUsize::new(0));
    for conn in listener.incoming() {
        let Ok(mut s) = conn else {
            thread::sleep(Duration::from_millis(50));
            continue;
        };
        if active.load(Ordering::SeqCst) >= MAX_CONN {
            let _ = http::write_response(&mut s, &Response::error(503), IO_LIMIT);
            continue;
        }
        active.fetch_add(1, Ordering::SeqCst);
        let (app, count) = (app.clone(), active.clone());
        let spawned = thread::Builder::new().spawn(move || {
            serve(s, &app);
            count.fetch_sub(1, Ordering::SeqCst);
        });
        if spawned.is_err() {
            active.fetch_sub(1, Ordering::SeqCst);
        }
    }
    Ok(())
}

fn main() -> ExitCode {
    match run() {
        Ok(()) => ExitCode::SUCCESS,
        Err(e) => {
            eprintln!("[gui] {e}");
            ExitCode::FAILURE
        }
    }
}
