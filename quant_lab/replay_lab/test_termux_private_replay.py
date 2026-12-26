"""Local no-private-data receipt/pinning tests; no phone is simulated as evidence."""
from hashlib import sha256
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
from types import SimpleNamespace
from zipfile import ZipFile

import termux_private_replay as launcher
from verify_termux_private_replay import verify


class PrivateTermuxDeckTest(unittest.TestCase):
    def test_path_allowlist_excludes_index_or_unapproved_bins(self):
        for rel in ("private/ahv.pine", "private/oracle1.json", "engine/runtime_probe/contract.py"):
            self.assertTrue(launcher._relative_allowed(rel))
        for rel in ("private/unapproved.pine", "engine/../pine_x.py", "replay-index/cache.tlp", "engine/malicious.so"):
            self.assertFalse(launcher._relative_allowed(rel))

    def test_bad_manifest_fails_before_copy(self):
        with tempfile.TemporaryDirectory() as root:
            root = Path(root)
            (root / "manifest.json").write_bytes(b"{}")
            (root / "staged").mkdir()
            with self.assertRaisesRegex(ValueError, "MANIFEST_SHA256_MISMATCH"):
                launcher._stage(root, root / "staged", "1" * 64)
            self.assertFalse(list((root / "staged").iterdir()))

    def test_symlink_and_wrong_fd_type_fail(self):
        with tempfile.TemporaryDirectory() as root:
            root = Path(root)
            source = root / "source"
            source.write_bytes(b"a")
            link = root / "link"
            link.symlink_to(source)
            with self.assertRaises(OSError):
                launcher._local_bytes(link, 10)
            with self.assertRaises((ValueError, OSError)):
                launcher._local_bytes(root, 10)

    def test_pss_rollup_is_bounded_optional_and_uses_only_total(self):
        valid = b"012-345 [rollup]\nRss: 997 kB\nPss: 439 kB\nPss_Dirty: 121 kB\n"
        self.assertEqual(launcher._parse_pss_rollup(valid), 439)
        for invalid in (b"", b"Pss_Dirty: 439 kB\n", valid + b"Pss: 1 kB\n",
                        b"Pss: 0 kB\n", b"Pss: 999999999 kB\n",
                        b"Pss: 439 bytes\n", valid + bytes(16384)):
            self.assertIsNone(launcher._parse_pss_rollup(invalid))
        with patch("builtins.open", side_effect=PermissionError):
            self.assertIsNone(launcher._self_pss_kib())

    def test_cold_runs_fresh_pine_session_without_a_store_and_checks_oracle(self):
        from pine_replay_durable_acceptance import state_sha
        from pine_replay_session import PineReplaySession, ReplayScript
        from pine_runtime import Bar
        source = '//@version=6\nindicator("Cold wiring witness")\nplot(close)\n'
        script = ReplayScript("synthetic", source)
        bars = tuple(Bar(i * 60000, (i + 1) * 60000, 10, 11, 9, 10, 1)
                     for i in range(launcher.ROWS))
        baseline = PineReplaySession(bars, [script], symbol="TEST", timeframe="1")
        reference = baseline.seek(launcher.COLD_TARGET)
        oracle = {"source_sha": launcher.PINE_DIGEST, "bars": launcher.ROWS,
                  "expected": {str(launcher.COLD_TARGET): state_sha(baseline, reference, script.key)}}
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            oracle_path = base / "oracle.json"
            oracle_path.write_text(json.dumps(oracle))
            opts = SimpleNamespace(oracle=oracle_path, store=base / "must-not-open")
            with patch("pine_replay_segment_acceptance._load_dataset",
                       return_value=(bars, script, "TEST", "1", launcher.PINE_DIGEST)):
                result = launcher._cold(opts)
                self.assertEqual(result["processed_bars"], 6000)
                self.assertFalse(result["disk_index"])
                self.assertTrue(result["oracle_match"])
                self.assertNotIn("diagnostics", result)
                from pine_runtime import PineRuntime
                step = PineRuntime.step
                with patch.object(launcher, "_self_pss_kib", side_effect=[123, None]):
                    profiled = launcher._cold(opts, profile=True)
                self.assertNotIn("diagnostic_memory", result)
                self.assertEqual(profiled["diagnostic_memory"], {
                    "scope": "local_cpython_process_pss_not_flutter_or_peak",
                    "before_engine_init_kib": 123,
                    "after_unindexed_seek_kib": None,
                })
                self.assertIs(PineRuntime.step, step)
                self.assertEqual(profiled["processed_bars"], 6000)
                self.assertTrue(profiled["oracle_match"])
                timing = profiled["diagnostics"]
                self.assertEqual(set(timing), {"dataset_and_oracle", "session_initialization",
                                                "unindexed_seek", "oracle_verification"})
                init, seek = timing["session_initialization"], timing["unindexed_seek"]
                self.assertEqual(init["phases"]["compile_pine"]["calls"], 1)
                self.assertEqual(init["phases"]["initialize_engines"]["calls"], 1)
                self.assertEqual(seek["phases"]["execution_and_runtime_output"]["calls"], 6000)
                self.assertEqual(seek["phases"]["graph_validation"]["calls"], 6000)
                for segment in (init, seek):
                    self.assertEqual(sum(row["wall_ns"] for row in segment["phases"].values()) +
                                     segment["unassigned_wall_ns"], segment["wall_ns"])
                variance = launcher._cold(opts, variance=True)
                seek = variance["diagnostics"]["unindexed_seek"]
                windows = seek["step_windows"]
                self.assertEqual(len(windows), 12)
                self.assertEqual([w["after_bar"] for w in windows],
                                 list(range(500, 6001, 500)))
                self.assertTrue(all(w["bars"] == 500 for w in windows))
                self.assertTrue(all(w["off_cpu_ns"] == max(0, w["wall_ns"] - w["thread_cpu_ns"])
                                    for w in windows))
                self.assertLessEqual(sum(w["thread_cpu_ns"] for w in windows), seek["thread_cpu_ns"])
                self.assertTrue(variance["oracle_match"])
                self.assertFalse(opts.store.exists())
                oracle["expected"]["6000"] = "0" * 64
                oracle_path.write_text(json.dumps(oracle))
                with self.assertRaisesRegex(ValueError, "COLD_SEEK_PARITY_FAILED"):
                    launcher._cold(opts)

    def test_new_package_uses_pinned_staged_bootstrap_and_separate_root(self):
        import repackage_verified_termux_replay as pack
        tree = "a" * 40
        repo = Path("staged-test-only")
        fixture = b"synthetic package witness; not original data"
        with tempfile.TemporaryDirectory() as tmp:
            dest = Path(tmp) / "new.zip"
            with (patch.object(pack, "read_verified_input",
                               return_value={"private/ahv.pine": fixture}),
                  patch.object(pack, "staged_engine", return_value=(tree, {})),
                  patch("subprocess.check_output", side_effect=lambda cmd, cwd: cmd[-1].encode())):
                result = pack.make_deck(repo, Path("unused"), dest, cold_qa=True)
                with self.assertRaises(FileExistsError):
                    pack.make_deck(repo, Path("unused"), dest, cold_qa=True)
            self.assertEqual(result["archive_sha256"], sha256(dest.read_bytes()).hexdigest())
            with ZipFile(dest) as archive:
                name = pack.COLD_QA_ROOT + "termux_private_replay.py"
                self.assertEqual(archive.read(name), b":quant_lab/replay_lab/termux_private_replay.py")
                meta = json.loads(archive.read(pack.COLD_QA_ROOT + "manifest.json"))
                self.assertEqual(meta["git_tree"], tree)
                self.assertEqual(meta["files"]["private/ahv.pine"], sha256(fixture).hexdigest())

    def test_linux_receipts_cannot_satisfy_android_gate(self):
        with tempfile.TemporaryDirectory() as root:
            root = Path(root)
            manifest = sha256(b"synthetic manifest").hexdigest()
            tree = "e" * 40
            context = {"execution": "linux_host_smoke_not_android", "machine": "x86_64", "page_bytes": 4096}
            paths = [root / f"{case}.json" for case in ("build", "seek")]
            build = {
                "retained_anchors": 638, "bars": 11481, "closed": 238, "fills": 461,
                "rejections": 0, "evictions": 0, "budget_bytes": 64 << 20,
                "pack_budget": 24, "max_pack_bytes": 8 << 20, "exact_disk_bytes": 59 << 20,
            }
            seek = {
                "actions": 4170, "matched": 4170, "output_sha256": launcher.SEEK_DIGEST,
                "index_anchors": 638, "plain_c_decoder_calls": 3200, "max_seconds": .75,
                "wall_seconds": 20, "cpu_seconds": 18, "peak_rss_kib": 64,
                "latency": {"actions":4170,"median_ms":225,"p95_ms":370,"p99_ms":420},
                "groups": {"arbitrary_indexed":{"actions":3364,"median_ms":300,
                           "p95_ms":430,"p99_ms":495,"max_seconds":.74}},
            }
            rows = []
            for case, file, result in zip(("build", "seek"), paths, (build, seek)):
                common = {"schema": 1, "case": case, "deck_manifest_sha256": manifest,
                          "git_tree": tree, "platform": context, "result": result,
                          "wall_seconds": 30, "cpu_seconds": 15, "peak_rss_kib": 100}
                rows.append(common)
                file.write_text(json.dumps(common), encoding="utf8")
            self.assertEqual(verify(*paths, manifest, tree, linux=True)["status"], "linux_reference_verified")
            with self.assertRaisesRegex(ValueError, "expected ARM64 Termux"):
                verify(*paths, manifest, tree)
            self.assertIsNone(verify(*paths, manifest, tree, linux=True)
                              ["latency"]["physical_android_performance_gate_passed"])
            seek["groups"]["arbitrary_indexed"]["p99_ms"] = 550
            paths[1].write_text(json.dumps(rows[1]), encoding="utf8")
            slow = verify(*paths, manifest, tree, linux=True)
            self.assertTrue(slow["parity_passed"])
            self.assertFalse(slow["latency"]["numeric_targets_met"])
            seek["tail"] = {"at_least_one_second": 0, "top": [
                {"ordinal": i, "wall_seconds": seek["max_seconds"], "cpu_seconds": .25,
                 "kind": "arbitrary_indexed", "processed": 7} for i in range(1, 17)]}
            seek["profiled_tail"] = True
            for row in seek["tail"]["top"]:
                row["instrumented"] = dict(wall_ns=10, thread_cpu_ns=9, off_cpu_ns=1,
                                            scheduler_runqueue_ns=None, phases=dict(
                                                gc_gen_2=dict(wall_ns=4, thread_cpu_ns=4, calls=1)),
                                            unassigned_wall_ns=6)
            vendor = dict(execution="termux_arm64_device", machine="aarch64", abi="arm64-v8a",
                          android_api=33, page_bytes=4096)
            for row in rows:
                row["platform"] = vendor
            for path, row in zip(paths, rows):
                path.write_text(json.dumps(row), encoding="utf8")
            probe = verify(*paths, manifest, tree)
            self.assertIsNone(probe["latency"]["physical_android_performance_gate_passed"])
            self.assertEqual(probe["latency"]["transitions_at_least_one_second"], 0)
            cold = root / "cold.json"
            c = dict(rows[0], case="cold", result={
                "target": 6000, "processed_bars": 6000, "disk_index": False,
                "memory_checkpoints": 0, "oracle_match": True,
                "engine_and_seek_wall_seconds": 9.999, "engine_and_seek_cpu_seconds": 8.9,
            })
            poisoned = dict(c, case="cold-profile")
            cold.write_text(json.dumps(poisoned))
            with self.assertRaisesRegex(ValueError, "distinct case receipts"):
                verify(*paths, manifest, tree, cold=cold)
            cold.write_text(json.dumps(c))
            self.assertIsNone(verify(*paths, manifest, tree, cold=cold)
                              ["original_arm64_latency_targets_met"])
            seek["profiled_tail"] = False
            for row in seek["tail"]["top"]:
                row.pop("instrumented")
            seek["groups"]["arbitrary_indexed"]["p99_ms"] = 499.9
            paths[1].write_text(json.dumps(rows[1]), encoding="utf8")
            self.assertTrue(verify(*paths, manifest, tree, cold=cold)
                            ["original_arm64_latency_targets_met"])
            for fixture in (build, seek):
                fixture["intermediate_output_omitted"] = True
            for file, row in zip(paths, rows):
                file.write_text(json.dumps(row))
            quiet_only = verify(*paths, manifest, tree, cold=cold, require_quiet_intermediate=True)
            self.assertTrue(quiet_only["latency"]["numeric_targets_met"])
            self.assertTrue(quiet_only["parity_passed"])
            self.assertEqual(quiet_only["latency"]["performance_gate_exclusions"],
                             ["experimental_quiet_intermediate"])
            self.assertIsNone(quiet_only["latency"]["physical_android_performance_gate_passed"])
            self.assertIsNone(quiet_only["original_arm64_latency_targets_met"])
            del build["intermediate_output_omitted"]
            paths[0].write_text(json.dumps(rows[0]))
            with self.assertRaisesRegex(ValueError, "different intermediate output modes"):
                verify(*paths, manifest, tree, cold=cold)
            del seek["intermediate_output_omitted"]
            tail = seek.pop("tail")
            paths[1].write_text(json.dumps(rows[1]))
            old_summary = verify(*paths, manifest, tree, cold=cold)
            self.assertEqual(old_summary["latency"]["performance_gate_exclusions"],
                             ["missing_slow_transition_count"])
            self.assertIsNone(old_summary["latency"]["physical_android_performance_gate_passed"])
            self.assertIsNone(old_summary["original_arm64_latency_targets_met"])
            seek["tail"] = tail
            paths[1].write_text(json.dumps(rows[1]))
            c["result"]["engine_and_seek_wall_seconds"] = 10
            cold.write_text(json.dumps(c))
            self.assertFalse(verify(*paths, manifest, tree, cold=cold)
                             ["original_arm64_latency_targets_met"])
            c["result"]["disk_index"] = True
            cold.write_text(json.dumps(c))
            with self.assertRaisesRegex(ValueError, "invalid verified cold seek"):
                verify(*paths, manifest, tree, cold=cold)
            seek["profiled_tail"] = True
            for row in seek["tail"]["top"]:
                row["instrumented"] = dict(wall_ns=10, thread_cpu_ns=9, off_cpu_ns=1,
                                            scheduler_runqueue_ns=None, phases=dict(
                                                gc_gen_2=dict(wall_ns=4, thread_cpu_ns=4, calls=1)),
                                            unassigned_wall_ns=6)

            seek["tail"]["top"][0]["instrumented"]["unassigned_wall_ns"] = 5
            paths[1].write_text(json.dumps(rows[1]), encoding="utf8")
            with self.assertRaisesRegex(ValueError, "inconsistent exclusive"):
                verify(*paths, manifest, tree)
            seek.pop("profiled_tail")
            seek.pop("tail")
            for row in rows:
                row["platform"] = context
            paths[0].write_text(json.dumps(rows[0]), encoding="utf8")
            seek["matched"] -= 1
            paths[1].write_text(json.dumps(rows[1]), encoding="utf8")
            with self.assertRaisesRegex(ValueError, "full plain C replay parity differs"):
                verify(*paths, manifest, tree, linux=True)
