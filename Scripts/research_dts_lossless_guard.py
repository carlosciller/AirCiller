"""Qualify the short FFmpeg FATE XLL vector only, never arbitrary media."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import zlib

SOURCE_SHA256 = "c0830af121ec78a8271d008999cc54b99843f17b9b33203bb9adbcbc3271d0a9"
# FFmpeg n9.0.1 tests/ref/fate/dca-xll_51_24_48_768. The .dtshd demuxer
# drops two 512-sample padding blocks before the four presentation blocks.
REFERENCE = ("03de31ea", "fdbede52", "280a9c97", "2d8de2d5")
BLOCK = 512 * 6 * 3
CORE = bytes.fromhex("7ffe8001")
EXSS = bytes.fromhex("64582025")
XLL = bytes.fromhex("41a29547")


def check_packet(packet):
    """One big-endian core + narrow, single-asset extension, as in this fixture."""
    if len(packet) < 8 or not packet.startswith(CORE):
        return "core"
    core_length = ((int.from_bytes(packet[5:8], "big") >> 4) & 0x3fff) + 1
    ext = packet[(core_length + 3) & ~3:]
    if len(ext) < 9 or not ext.startswith(EXSS):
        return "extension"
    if ext[5] & 0xe0:
        return "unsupported"
    # Eight header-size and sixteen frame-size bits follow bit 42.
    header_size = ((int.from_bytes(ext[5:7], "big") >> 5) & 0xff) + 1
    frame_size = ((int.from_bytes(ext[6:9], "big") >> 5) & 0xffff) + 1
    if header_size < 9 or frame_size != len(ext) or header_size + len(XLL) > frame_size:
        return "length"
    return "framed" if ext.startswith(XLL, header_size) else "xll"


def checksums(pcm):
    return [f"{zlib.adler32(pcm[i:i+BLOCK], 0):08x}" for i in range(0, len(pcm), BLOCK)]


def boundaries(source, engine, data):
    raw = subprocess.check_output([
        str(engine / "ffprobe"), "-v", "error", "-select_streams", "a:0", "-show_packets",
        "-show_entries", "packet=pos,size", "-of", "json", str(source)
    ], timeout=15)
    packets = [(int(p["pos"]), int(p["size"])) for p in json.loads(raw)["packets"]]
    if len(packets) != 6 or any(pos < 0 or size <= 0 or pos + size > len(data)
                                or check_packet(data[pos:pos+size]) != "framed" for pos, size in packets):
        raise ValueError("Unexpected packetization of the pinned FATE sample")
    return packets


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("source", "engine", "output"):
        parser.add_argument("--" + name, type=Path, required=True)
    args = parser.parse_args()
    if not args.source.is_file() or args.source.stat().st_size > 1_048_576:
        raise ValueError("Use the short FATE XLL fixture")
    data = args.source.read_bytes()
    if hashlib.sha256(data).hexdigest() != SOURCE_SHA256:
        raise ValueError("Expected FFmpeg FATE xll_51_24_48_768.dtshd")
    engine = args.engine.resolve()
    packets = boundaries(args.source, engine, data)
    start, size = packets[3]
    extension = data.index(EXSS, start, start + size)
    xll = data.index(XLL, extension, start + size)
    args.output.mkdir(parents=True, exist_ok=False)
    rows = []
    for label, offset, name in (
        ("original", None, None),
        ("damaged", xll, "damaged-xll-sync"),
        ("missingExtension", extension, "missing-extension-sync"),
        ("payload", xll + 1536, "damaged-xll-payload"),
    ):
        source = args.source
        sample = bytearray(data)
        if offset is not None:
            sample[offset] ^= 1
            source = args.output / (name + ".dtshd")
            source.write_bytes(sample)
        flac = args.output / (label + ".flac")
        command = [str(engine / "ffmpeg"), "-hide_banner", "-nostdin", "-n", "-v", "verbose", "-noauto_conversion_filters",
                   "-xerror", "-err_detect", "explode", "-core_only", "0", "-i", str(source.resolve()),
                   "-map", "0:a:0", "-af", "aresample=isf=s32p:osf=s32", "-c:a", "flac", str(flac.resolve())]
        result = subprocess.run(command, capture_output=True, timeout=30)
        row = {"case": label, "exitCode": result.returncode,
               "invalidXLLSyncReported": b"Invalid XLL sync word" in result.stderr,
               "forcedRecoveryReported": b"Forcing XLL recovery mode" in result.stderr}
        metadata = json.loads(subprocess.check_output([
            str(engine / "ffprobe"), "-v", "error", "-show_streams", "-of", "json", str(source)
        ], stderr=subprocess.PIPE, timeout=30))["streams"][0]
        row["inputMetadata"] = {key: metadata.get(key) for key in (
            "profile", "sample_fmt", "sample_rate", "channels", "channel_layout", "bits_per_raw_sample")}
        if result.returncode == 0:
            pcm = subprocess.check_output([str(engine / "ffmpeg"), "-v", "error", "-i", str(flac),
                                           "-c:a", "pcm_s24le", "-f", "s24le", "pipe:1"], stderr=subprocess.PIPE, timeout=30)
            row.update(decodedBytes=len(pcm), decodedSHA256=hashlib.sha256(pcm).hexdigest())
            row["presentationChecksums"] = checksums(pcm)
        row["packetChecks"] = [check_packet(sample[pos:pos+n]) for pos, n in packets]
        row["matchesReference"] = (row["exitCode"] == 0 and row["decodedBytes"] == BLOCK * len(REFERENCE)
                                   and row["presentationChecksums"] == list(REFERENCE))
        rows.append(row)
    if args.source.read_bytes() != data:
        raise ValueError("Original input changed")
    report = {"sourceSHA256": SOURCE_SHA256, "sourceUnchanged": True, "audioPackets": len(packets),
              "receiverTested": False, "cases": rows}
    with (args.output / "report.json").open("x") as output:
        json.dump(report, output, indent=2)
        output.write("\n")
    print(json.dumps(report, indent=2))
    if not rows[0]["matchesReference"] or any(row["matchesReference"] for row in rows[1:]):
        raise SystemExit("Unexpected reference result; review the saved measurements")


if __name__ == "__main__":
    main()
