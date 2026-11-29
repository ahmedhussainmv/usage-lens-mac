pub mod collector;
pub mod pricing;
pub mod demo;
pub mod update;
pub mod store;
pub mod widget_snapshot;

#[cfg(target_os = "macos")]
pub mod charts;
#[cfg(target_os = "macos")]
pub mod ui;
