//! Listens on the given address and serves [`crate::app`] until the process is asked to stop.

use std::{io, net::SocketAddr};

use tokio::{net::TcpListener, runtime::Runtime};

use crate::app;

/// Resolves on Ctrl+C, and on SIGTERM where the system has it.
async fn stop_requested() {
    let interrupt = async {
        if let Err(err) = tokio::signal::ctrl_c().await {
            tracing::error!("cannot listen for Ctrl+C: {err}");
            std::future::pending::<()>().await;
        }
    };
    #[cfg(unix)]
    let terminate = async {
        use tokio::signal::unix::{SignalKind, signal};

        match signal(SignalKind::terminate()) {
            Ok(mut stream) => {
                stream.recv().await;
            }
            Err(err) => {
                tracing::error!("cannot listen for SIGTERM: {err}");
                std::future::pending::<()>().await;
            }
        }
    };
    #[cfg(not(unix))]
    let terminate = std::future::pending::<()>();

    tokio::select! {
        () = interrupt => {}
        () = terminate => {}
    }
}

/// Serve the API on `address` until a stop signal arrives.
///
/// # Errors
///
/// Returns the I/O error when the runtime cannot start, the address cannot be used or serving fails.
pub fn serve(address: SocketAddr) -> io::Result<()> {
    Runtime::new()?.block_on(async {
        let listener = TcpListener::bind(address).await?;
        // The real address: with port 0 the system chooses one.
        tracing::info!("listening on http://{}", listener.local_addr()?);
        axum::serve(listener, app::router())
            .with_graceful_shutdown(stop_requested())
            .await?;
        tracing::info!("stopped");
        Ok(())
    })
}
