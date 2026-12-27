#!/usr/bin/env python3
"""Make a private, silent test library. Run on macOS, with a new output directory."""
import argparse
import json
import shutil
import struct
import subprocess
import tempfile
import wave
import zipfile
from pathlib import Path


def field(text):
    data = text.encode("utf-8")
    return struct.pack("<I", len(data)) + data


def tagged_flac(audio, title, artist, album, number):
    assert audio.startswith(b"fLaC")
    pos = 4
    blocks = []
    while True:
        kind = audio[pos]
        size = int.from_bytes(audio[pos + 1:pos + 4], "big")
        pos += 4
        if kind & 127 not in (1, 4):
            blocks.append(bytes([kind & 127]) + size.to_bytes(3, "big") + audio[pos:pos + size])
        pos += size
        if kind & 128:
            break
    tags = [
        f"TITLE={title}", f"ARTIST={artist}", f"ALBUM={album}",
        f"ALBUMARTIST={artist}", f"TRACKNUMBER={number}", "DATE=2026",
        "REPLAYGAIN_TRACK_GAIN=-2.00 dB"
    ]
    content = field("Sonara iOS tests") + struct.pack("<I", len(tags)) + b"".join(map(field, tags))
    return b"fLaC" + b"".join(blocks) + b"\x84" + len(content).to_bytes(3, "big") + content + audio[pos:]


def generate(destination):
    destination.mkdir(parents=True, exist_ok=False)
    plugin(destination)
    icons = Path(__file__).resolve().parents[2] / "assets" / "app_icons"
    with tempfile.TemporaryDirectory() as temp:
        src = Path(temp, "silence.wav")
        sample = Path(temp, "silence.flac")
        with wave.open(str(src), "wb") as stream:
            stream.setparams((2, 2, 44100, 0, "NONE", ""))
            for _ in range(90):
                stream.writeframes(bytes(4 * 44100))
        subprocess.run(["/usr/bin/afconvert", "-f", "flac", "-d", "flac", str(src), str(sample)], check=True)
        audio = sample.read_bytes()
        for i, (name, artist, color) in enumerate((
            ("Aurora", "Sonara Lab", 3), ("Tide Pool", "Local Audio", 5),
            ("琥珀色", "声音实验室", 7), ("Prism", "Sonara Lab", 11)
        )):
            album = destination / name
            album.mkdir()
            shutil.copyfile(icons / f"{color}.png", album / "cover.png")
            for n in range(1, 5):
                title = f"{name} {n:02}"
                path = album / title
                path.with_suffix(".flac").write_bytes(tagged_flac(audio, title, artist, name, n))
                for suffix, prefix in [(".lrc", "Playback test"), (".trans.lrc", "播放测试")]:
                    path.with_suffix(suffix).write_text(
                        "".join(f"[{sec // 60:02}:{sec % 60:02}.00]{prefix} · {sec:02}\n" for sec in range(0, 90, 3)),
                        encoding="utf-8")
        # No cover or tags. This exercises the fallback filename and artwork.
        shutil.copyfile(src, destination / "Waveform Check.wav")


def plugin(destination):
    """Offline QuickJS source exercising the normal package loader, never a network endpoint."""
    manifest = {
        "id": "iosfixture", "name": "Offline Fixture", "version": "1.0.0",
        "main": "index.js", "permissions": {"network": []},
        "settings": [{"key": "city", "label": "City"}]
    }
    script = """
export async function search({query}) {
  return {tracks: [{id: "sample", name: query, duration: 123000,
      artists: [{id: "lab", name: "Sonara Lab"}], album: {id: "demo", name: "Test"}}]};
}
export function testConnection({settings}) {
  return {message: "Connected " + settings.city};
}
"""
    with zipfile.ZipFile(destination / "OfflinePlugin.zip", "w", zipfile.ZIP_DEFLATED) as archive:
        archive.writestr("plugin.json", json.dumps(manifest))
        archive.writestr("index.js", script)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("destination", type=Path)
    generate(parser.parse_args().destination)
