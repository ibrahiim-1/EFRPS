"""Explicit per-address BLE code persistence using current-user Windows DPAPI.

This is application-level trusted-proximity authorization, not BLE bonding.
Never put codes in argv, environment variables, reports or exception messages.
"""
import ctypes
from ctypes import wintypes
import getpass
import json
import os
from pathlib import Path
import re
import tempfile

PAIRING_ERRORS = {
    'invalid_ble_pair_code', 'ble_saved_pairing_requires_windows',
    'ble_saved_pairing_directory_unavailable', 'ble_saved_pairing_protection_failed',
    'ble_saved_pairing_unavailable_reprovision',
}


def normalize_address(address):
    if not re.fullmatch(r'(?:[0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}', address):
        raise ValueError('explicit_windows_ble_address_required')
    return address.upper()


def validate_code(code):
    if not isinstance(code, str) or not re.fullmatch(r'[0-9a-f]{32}', code):
        raise ValueError('invalid_ble_pair_code')
    return code


def _dpapi(data, *, decrypt=False):
    if os.name != 'nt':
        raise ValueError('ble_saved_pairing_requires_windows')

    class Blob(ctypes.Structure):
        _fields_ = [('size', wintypes.DWORD), ('data', ctypes.POINTER(ctypes.c_ubyte))]

    crypt = ctypes.WinDLL('crypt32', use_last_error=True)
    kernel = ctypes.WinDLL('kernel32', use_last_error=True)
    protect = crypt.CryptProtectData
    unprotect = crypt.CryptUnprotectData
    protect.argtypes = [ctypes.POINTER(Blob), wintypes.LPCWSTR, ctypes.POINTER(Blob),
                        ctypes.c_void_p, ctypes.c_void_p, wintypes.DWORD, ctypes.POINTER(Blob)]
    unprotect.argtypes = [ctypes.POINTER(Blob), ctypes.c_void_p, ctypes.POINTER(Blob),
                          ctypes.c_void_p, ctypes.c_void_p, wintypes.DWORD, ctypes.POINTER(Blob)]
    protect.restype = unprotect.restype = wintypes.BOOL
    kernel.LocalFree.argtypes = [ctypes.c_void_p]
    kernel.LocalFree.restype = ctypes.c_void_p
    buffer = (ctypes.c_ubyte * len(data)).from_buffer_copy(data)
    incoming, outgoing = Blob(len(data), buffer), Blob()
    operation = unprotect if decrypt else protect
    # UI_FORBIDDEN only; never LOCAL_MACHINE (which would allow other users).
    if not operation(ctypes.byref(incoming), None, None, None, None, 1, ctypes.byref(outgoing)):
        raise ValueError('ble_saved_pairing_protection_failed')
    try:
        return ctypes.string_at(outgoing.data, outgoing.size)
    finally:
        kernel.LocalFree(outgoing.data)


class PairingStore:
    def __init__(self, directory=None):
        if directory is None:
            local = os.environ.get('LOCALAPPDATA')
            if not local:
                raise ValueError('ble_saved_pairing_directory_unavailable')
            directory = Path(local) / 'EFRPS/ble-pairing'
        self.directory = Path(directory)

    def path(self, address):
        return self.directory / (normalize_address(address).replace(':', '') + '.dpapi')

    def save(self, address, code):
        address, code = normalize_address(address), validate_code(code)
        payload = json.dumps({'version': 1, 'address': address, 'code': code}).encode('utf-8')
        encrypted = _dpapi(payload)
        self.directory.mkdir(parents=True, exist_ok=True)
        temporary = None
        try:
            with tempfile.NamedTemporaryFile(dir=self.directory, prefix='.pair-', delete=False) as handle:
                temporary = Path(handle.name)
                handle.write(encrypted)
                handle.flush()
                os.fsync(handle.fileno())
            os.replace(temporary, self.path(address))
        finally:
            if temporary is not None:
                temporary.unlink(missing_ok=True)

    def load(self, address):
        address = normalize_address(address)
        try:
            encrypted = self.path(address).read_bytes()
            if not 1 <= len(encrypted) <= 4096:
                raise ValueError()
            payload = json.loads(_dpapi(encrypted, decrypt=True))
            if payload.get('version') != 1 or payload.get('address') != address:
                raise ValueError()
            return validate_code(payload.get('code'))
        except (OSError, ValueError, TypeError, AttributeError):
            raise ValueError('ble_saved_pairing_unavailable_reprovision') from None


def add_pairing_arguments(parser):
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument('--save-pair-code', action='store_true',
                      help='Prompt once and save/replace this address code with Windows user encryption')
    mode.add_argument('--use-saved-pair-code', action='store_true',
                      help='Load this address code without a prompt; missing/invalid store refuses')


def select_pair_code(args):
    """Call only AFTER the caller's mount/configuration gates, before job claim."""
    address = normalize_address(args.address)
    if args.use_saved_pair_code:
        code = PairingStore().load(address)
        print('ble_pairing=loaded windows_user_protected', flush=True)
        return code
    code = validate_code(getpass.getpass('BLE board code (hidden; do not share): ').strip())
    if args.save_pair_code:
        PairingStore().save(address, code)
        print('ble_pairing=saved windows_user_protected board_auth_pending', flush=True)
    return code
