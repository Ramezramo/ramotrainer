import subprocess
import os
from dotenv import load_dotenv  # pip install python-dotenv

# ─────────────────────────── IP Rotation Config ───────────────────────────
load_dotenv()  # loads from .env file if present

# Read from environment / .env file:
#   NEW_IP        = the full IP to assign  (e.g. "192.168.1.150")
#   SUBNET_MASK   = subnet mask            (default: "255.255.255.0")
#   GATEWAY       = default gateway        (e.g. "192.168.1.1")  — optional
#
# Example .env file:
#   NEW_IP=192.168.1.150
#   SUBNET_MASK=255.255.255.0
#   GATEWAY=192.168.1.1

NEW_IP      = os.getenv("NEW_IP")
SUBNET_MASK = os.getenv("SUBNET_MASK", "255.255.255.0")
GATEWAY     = os.getenv("GATEWAY")  # optional


def get_all_interfaces() -> list[tuple[str, str]]:
    """
    Return list of (interface_name, current_ip) for ALL non-loopback
    interfaces that have an IPv4 address assigned.
    """
    results = []
    for iface, addrs in psutil.net_if_addrs().items():
        for addr in addrs:
            if addr.family == socket.AF_INET and not addr.address.startswith("127."):
                results.append((iface, addr.address))
    return results


def change_ip_windows(iface: str, new_ip: str, mask: str, gateway: str | None) -> None:
    """
    Change the IPv4 address of a named Windows interface using netsh.
    Requires the script to be run as Administrator.
    """
    # Build netsh command — gateway is optional
    if gateway:
        cmd = [
            "netsh", "interface", "ip", "set", "address",
            f"name={iface}",
            "source=static",
            f"addr={new_ip}",
            f"mask={mask}",
            f"gateway={gateway}",
            "gwmetric=1",
        ]
    else:
        cmd = [
            "netsh", "interface", "ip", "set", "address",
            f"name={iface}",
            "source=static",
            f"addr={new_ip}",
            f"mask={mask}",
        ]

    result = subprocess.run(cmd, capture_output=True, text=True)

    if result.returncode != 0:
        raise RuntimeError(
            f"netsh failed for '{iface}': {result.stderr.strip() or result.stdout.strip()}"
        )


def change_all_ips() -> None:
    """
    Apply NEW_IP to every non-loopback interface found on the machine.
    Skips gracefully if NEW_IP is not configured.
    """
    if not NEW_IP:
        print("[IP Changer] NEW_IP not set — skipping IP change.")
        print("[IP Changer] Set NEW_IP in your .env file or as an environment variable.")
        return

    interfaces = get_all_interfaces()
    if not interfaces:
        print("[IP Changer] No non-loopback interfaces found — skipping.")
        return

    print(f"[IP Changer] Target IP  : {NEW_IP}")
    print(f"[IP Changer] Subnet mask: {SUBNET_MASK}")
    print(f"[IP Changer] Gateway    : {GATEWAY or '(not set)'}")
    print(f"[IP Changer] Interfaces : {len(interfaces)} found")

    for iface, current_ip in interfaces:
        print(f"\n[IP Changer]   [{iface}]")
        print(f"[IP Changer]     Old IP : {current_ip}")
        try:
            change_ip_windows(iface, NEW_IP, SUBNET_MASK, GATEWAY)
            print(f"[IP Changer]     New IP : {NEW_IP}  ✓")
        except RuntimeError as e:
            print(f"[IP Changer]     FAILED : {e}")