//! Routes of the API. Only the liveness probe so far; every other path answers 404.

use std::time::Instant;

use axum::{
    Json, Router,
    extract::State,
    http::header::{CACHE_CONTROL, HeaderName},
    routing::get,
};
use common::VERSION;
use serde::Serialize;

/// Body of `GET /api/v1/health`.
#[derive(Debug, Serialize)]
struct Health {
    status: &'static str,
    version: &'static str,
    uptime_seconds: u64,
}

/// Liveness probe: no hardware, disk or network, so it cannot report a false failure.
async fn health(State(started): State<Instant>) -> ([(HeaderName, &'static str); 1], Json<Health>) {
    let body = Health {
        status: "ok",
        version: VERSION,
        uptime_seconds: started.elapsed().as_secs(),
    };
    ([(CACHE_CONTROL, "no-store")], Json(body))
}

/// The application, counting its uptime from now.
pub fn router() -> Router {
    Router::new()
        .route("/api/v1/health", get(health))
        .with_state(Instant::now())
}
