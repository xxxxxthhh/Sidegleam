"""Offline CI check for unintended app capabilities and local paths."""
from pathlib import Path
import re

restricted = {
    r"\bURLSession\w*|\bSecItem\w*": {"WorkspaceTypes"},
    r"import EventKit|\bEKEventStore\b": {"TaskBoardReminders"},
    r"import UserNotifications|\bUNUserNotificationCenter\b": {"PriceAlertsStore"},
    r"\bProcess\s*\(|NSAppleScript|NWConnection|/Users/|ProcessInfo\.processInfo\.environment": set(),
}
for path in Path("Sources").rglob("*.swift"):
    body = path.read_text()
    for pattern, allowed in restricted.items():
        if path.stem not in allowed and re.search(pattern, body):
            raise SystemExit(f"Unexpected capability in {path}: {pattern}")
    if path.stem in {"Dashboard", "Instruments", "PriceChart"}:
        if re.search(r"WebClient|Vault|FileManager|UserDefaults|EKEvent|WorkspaceAccess|NotificationCenter|URLRequest", body):
            raise SystemExit(f"Demo isolation violation in {path}")
# Paid data that is licensed to one person must not arrive with ported code, fixtures or notes.
licensed_source = re.compile(rb"equibles\.com|\beq_[A-Za-z0-9]{16,}", re.IGNORECASE)
for folder in ("Sources", "Tests", "Resources", "docs"):
    for path in Path(folder).rglob("*"):
        if path.is_file() and licensed_source.search(path.read_bytes()):
            raise SystemExit(f"Licensed data source or key in {path}")
print("Capability check passed")
