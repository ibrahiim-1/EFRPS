"""Synthetic-only persistence/reprovision probe inside the ONE BLE rehearsal."""
from contextlib import redirect_stdout
import io
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import Mock, patch

from ai.runtime.ble_pairing import PairingStore, select_pair_code
from ai.verification.ble_send_fixture import run_fixture
from ai.verification.verify_ble_patient_worker import CODE

ADDRESS = '14:63:93:93:D2:5E'


def verify_saved_pairing(test, root):
    # Executes production C++ load/create/cold-boot/rotation/failure policy in WASM.
    stats, wire = run_fixture()
    test.assertEqual(stats['recovery']['count'], 1001)
    test.assertEqual(len(wire), 1001*20)
    directory = Path(root)/'synthetic-pairing'
    store = PairingStore(directory)
    output = io.StringIO()
    args = SimpleNamespace(address=ADDRESS, save_pair_code=True, use_saved_pair_code=False)
    with patch('ai.runtime.ble_pairing.PairingStore', return_value=store), patch(
            'ai.runtime.ble_pairing.getpass.getpass', return_value=CODE), redirect_stdout(output):
        test.assertEqual(select_pair_code(args), CODE)
    encrypted = store.path(ADDRESS).read_bytes()
    test.assertNotIn(CODE.encode(), encrypted)
    test.assertNotIn(CODE, output.getvalue())
    # Recreate the store and load after a simulated laptop/board cold restart.
    test.saved_pairing_store = PairingStore(directory)
    args.save_pair_code, args.use_saved_pair_code = False, True
    denied = Mock(side_effect=AssertionError('Saved code must not prompt'))
    with patch('ai.runtime.ble_pairing.PairingStore', return_value=test.saved_pairing_store), patch(
            'ai.runtime.ble_pairing.getpass.getpass', denied), redirect_stdout(output):
        test.assertEqual(select_pair_code(args), CODE)
    denied.assert_not_called()
    wrong = '00:11:22:33:44:55'
    with test.assertRaisesRegex(ValueError, 'unavailable_reprovision'): store.load(wrong)
    store.path(wrong).write_bytes(encrypted)
    with test.assertRaisesRegex(ValueError, 'unavailable_reprovision'): store.load(wrong)
    store.path(ADDRESS).write_bytes(encrypted[:-8] + b'corrupt!')
    with test.assertRaisesRegex(ValueError, 'unavailable_reprovision'): store.load(ADDRESS)
    store.path(ADDRESS).write_bytes(encrypted)
    with patch('ai.runtime.ble_pairing._dpapi', side_effect=ValueError('synthetic protection failure')):
        with test.assertRaises(ValueError): store.save(ADDRESS, '2'*32)
    test.assertEqual(store.load(ADDRESS), CODE)
    # Explicit provisioning replaces a rotated key; no silent fallback/reconnect.
    store.save(ADDRESS, '2'*32)
    test.assertEqual(PairingStore(directory).load(ADDRESS), '2'*32)
    store.save(ADDRESS, CODE)
    print('ble_persistent_pairing_probe=passed production_cpp_policy_synthetic_nvs '
          'windows_user_dpapi_synthetic_codes cold_load_address_tamper_rotation_refusal no_radio')
