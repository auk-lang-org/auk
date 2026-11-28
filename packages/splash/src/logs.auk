/// Logging (internal): levels and the lines splash writes on stderr.

pub fn rank(splash.Quiet): int = 0
pub fn rank(splash.Info): int = 1
pub fn rank(splash.Debug): int = 2

pub fn name(splash.Quiet): str = "quiet"
pub fn name(splash.Info): str = "info"
pub fn name(splash.Debug): str = "debug"

/// Write `msg` (on stderr) if `level` is at least `min`.
pub fn say(level: splash.Log, min: splash.Log, msg: str) {
  if says(level, min) {
    eprint("splash {msg}")
  }
}

/// Would `say(level, min, ...)` write? Asked first where building the message costs something.
pub fn says(level: splash.Log, min: splash.Log): bool = rank(level) >= rank(min)

/// A session id, shortened for logs.
pub fn short_id(sid: str): str = if sid.len() > 8 { sid[0..8] } else { sid }
