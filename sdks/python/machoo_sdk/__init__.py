"""Zero-dependency Python 3 thin client for MacHooSDK out-of-process Unix socket IPC."""

from .client import MacHooClient, MacHooWireError
from .ui import (
    button,
    copyable_code,
    glass_card,
    hover_overlay,
    hstack,
    keyed,
    link,
    live_timer,
    markdown,
    media_artwork,
    media_progress,
    progress,
    styled,
    symbol,
    text,
    vstack,
)

__all__ = [
    "MacHooClient",
    "MacHooWireError",
    "button",
    "copyable_code",
    "glass_card",
    "hover_overlay",
    "hstack",
    "keyed",
    "link",
    "live_timer",
    "markdown",
    "media_artwork",
    "media_progress",
    "progress",
    "styled",
    "symbol",
    "text",
    "vstack",
]
