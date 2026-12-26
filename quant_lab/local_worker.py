"""Owner-only local research worker, not a cloud service or scheduler."""
import argparse
from hashlib import sha256
import json
import os
from pathlib import Path
import stat
from tempfile import NamedTemporaryFile

from jobs import JobQueue
from market_data import MAX_BYTES, load_dataset, load_dataset_bytes
from pipeline import arabic_report, canonical, development, scope


class LocalLab:
    def __init__(self, root, *, queue_factory=JobQueue):
        self.root=Path(root)
        self.root.mkdir(mode=0o700,parents=True,exist_ok=True)
        mode=self.root.lstat().st_mode
        if not stat.S_ISDIR(mode) or mode & 0o077 or self.root.stat().st_uid != os.getuid():
            raise ValueError("worker directory must be owner-only (mode 0700)")
        self.queue=queue_factory(self.root/"jobs.sqlite")

    def strategy_registry(self):
        """Open the owner-local draft registry without starting a worker."""
        from strategy_registry import StrategyRegistry
        return StrategyRegistry(self)

    def experiment_identity(self, revision, seed_job_id):
        """Describe an offline intent; never enqueue or execute its draft."""
        from experiment_identity import identify

        return identify(self, revision, seed_job_id)

    def record_development_intent(self, revision, seed_job_id):
        """Persist a checked development identity; do not schedule a draft."""
        from experiment_identity import record

        return record(self, revision, seed_job_id)

    def inspect_development_intent(self, identifier):
        """Check development inputs and compile only; never enqueue a strategy."""
        from experiment_identity import verify_record

        receipt = verify_record(self, identifier)
        proof = self.strategy_registry().compile_draft(receipt["strategy_revision_sha256"])
        proof["diagnostics"] = [
            {key: row[key] for key in ("code", "line", "column")}
            for row in proof["diagnostics"]
        ]
        return {
            "schema": 1,
            "scope": "local_development_preflight_only",
            "intent": receipt,
            "compile": proof,
            "strategy_declaration_confirmed": proof["outcome"] == "accepted"
            and proof["script_kind"] == "strategy",
            "executed": False,
            "validation_performed": False,
        }

    def phase1_capabilities(self, *, seed_job_id=None):
        """Summarize existing read policy without granting or running anything."""
        from phase1_capabilities import project

        return project(self.queue, seed_job_id=seed_job_id)

    def put(self, blob):
        key=sha256(blob).hexdigest()
        target=self.root/key
        # Publish a fully written content-addressed file without replacing an
        # existing artifact even if two workers produce identical output.
        with NamedTemporaryFile(dir=self.root, prefix=".desk-artifact-", delete=False) as temp:
            try:
                temp.write(blob)
                temp.flush()
                os.fsync(temp.fileno())
                try:
                    os.link(temp.name,target)
                except FileExistsError:
                    self.get(key,max_bytes=len(blob))
                directory_fd=os.open(self.root,os.O_RDONLY)
                try:
                    os.fsync(directory_fd)
                finally:
                    os.close(directory_fd)
            finally:
                os.unlink(temp.name)
        return key

    def get(self, key, *,max_bytes=MAX_BYTES):
        if len(key)!=64 or any(c not in "0123456789abcdef" for c in key):
            raise ValueError("invalid artifact identifier")
        fd=os.open(self.root/key,os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
        with os.fdopen(fd,"rb") as f:
            data = os.fstat(f.fileno())
            if not stat.S_ISREG(data.st_mode) or data.st_size > max_bytes:
                raise ValueError("artifact integrity check failed")
            blob=f.read(max_bytes+1)
        if len(blob)>max_bytes or sha256(blob).hexdigest()!=key:
            raise ValueError("artifact integrity check failed")
        return blob

    def enqueue_development(self,request_id,csv,manifest,study_bars):
        data=load_dataset(csv,manifest)
        expected=data.receipt
        if type(study_bars) is not int or study_bars<500 or len(data.bars)!=study_bars*4//5:
            raise ValueError("only the 80% development segment can be queued")
        # Import immutable copies. Detect changes between check and copy.
        with Path(csv).open("rb") as f:
            raw=f.read(MAX_BYTES+1)
        with Path(manifest).open("rb") as f:
            meta=f.read(131073)
        if (len(raw)>MAX_BYTES or len(meta)>131072
                or expected["sha256"]!=sha256(raw).hexdigest()
                or expected["manifest_sha256"]!=sha256(meta).hexdigest()):
            raise ValueError("input changed during enqueue")
        input_id=self.put(raw)
        receipt={"study_bars":study_bars,"manifest":self.put(meta),"receipt":expected}
        plan_id=self.put(canonical(receipt).encode())
        return self.queue.enqueue(request_id,"development",*scope(data),input_id,plan_id)

    def run_development(self,lease):
        plan=json.loads(self.get(lease.receipt_sha256,max_bytes=512000))
        manifest = self.get(plan["manifest"],max_bytes=131072)
        raw = self.get(lease.input_sha256)
        dataset = load_dataset_bytes(raw, manifest)
        if (dataset.receipt!=plan["receipt"] or dataset.receipt["sha256"]!=lease.input_sha256
                or scope(dataset)!=(lease.provider,lease.symbol,lease.timeframe)):
            raise ValueError("queued source does not match its audited receipt")
        report=development(dataset,plan["study_bars"])
        report["arabic_report"]=arabic_report(report)
        report["queue_job_id"]=lease.job_id
        report["research_spec_sha256"]=lease.receipt_sha256
        return self.put((canonical(report)+"\n").encode())

    def once(self):
        return self.queue.run_one({"development":self.run_development},lease_seconds=900)


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--root",required=True,type=Path)
    commands=p.add_subparsers(dest="command",required=True)
    q=commands.add_parser("enqueue")
    for field in ("request_id","csv","manifest"):
        q.add_argument(field)
    q.add_argument("--study-bars",type=int,required=True)
    commands.add_parser("work-once")
    for name in ("status","result"):
        commands.add_parser(name).add_argument("job_id")
    lineage = commands.add_parser("strategy-lineage", help="Read local draft revision metadata")
    lineage.add_argument("strategy_id")
    commands.add_parser("verify-draft", help="Compile a pinned Pine draft without running it").add_argument("revision")
    commands.add_parser("read-intent", help="Read a recorded development identity without opening data").add_argument("experiment_sha256")
    record = commands.add_parser("record-intent", help="Record a checked development intent without starting a job")
    record.add_argument("revision")
    record.add_argument("seed_job_id")
    commands.add_parser("verify-intent", help="Recheck recorded development pins without starting work").add_argument("experiment_sha256")
    commands.add_parser("inspect-intent", help="Recheck development pins and compile only").add_argument("experiment_sha256")
    commands.add_parser("backtest-intent", help="Run one verified development-only Pine backtest").add_argument("experiment_sha256")
    commands.add_parser("read-backtest", help="Read an immutable development backtest report").add_argument("experiment_sha256")
    commands.add_parser("run-research", help="Run bounded owner-local research roles").add_argument("experiment_sha256")
    commands.add_parser("export-research", help="Export checked research timeline with a checksum").add_argument("experiment_sha256")
    hypothesis = commands.add_parser("draft-research-hypothesis", help="Draft one offline-only hypothesis from verified Market Scout evidence")
    hypothesis.add_argument("experiment_sha256")
    hypothesis.add_argument("--token-budget", type=int, required=True)
    commands.add_parser("read-research-hypothesis", help="Reopen a checked offline draft hypothesis").add_argument("experiment_sha256")
    commands.add_parser("audit-research-boundaries", help="Check saved development split and risk evidence offline").add_argument("experiment_sha256")
    commands.add_parser("read-research", help="Read checked local research progress").add_argument("experiment_sha256")
    commands.add_parser("read-market-profile", help="Read closed-bar Market Scout evidence").add_argument("experiment_sha256")
    commands.add_parser("export-market-profile", help="Export Market Scout evidence and timeline witness").add_argument("experiment_sha256")
    commands.add_parser("validate-intent", help="Run a forward development diagnostic, not qualification").add_argument("experiment_sha256")
    commands.add_parser("read-validation", help="Read the immutable forward diagnostic").add_argument("experiment_sha256")
    commands.add_parser("list-intents", help="List verified local intent metadata without opening data")
    roles = commands.add_parser("research-roles", help="Read policy, not agent runtime status")
    roles.add_argument("--seed-job-id")
    a=p.parse_args()
    lab=LocalLab(a.root)
    if a.command=="enqueue":
        print(lab.enqueue_development(a.request_id,a.csv,a.manifest,a.study_bars))
    elif a.command=="work-once":
        print(lab.once() or "")
    elif a.command in {"strategy-lineage", "research-roles", "verify-draft", "read-intent", "record-intent", "list-intents", "verify-intent", "inspect-intent", "backtest-intent", "read-backtest", "validate-intent", "read-validation", "audit-research-boundaries", "run-research", "read-research", "export-research", "read-market-profile", "export-market-profile", "draft-research-hypothesis", "read-research-hypothesis"}:
        try:
            if a.command == "strategy-lineage":
                chain = lab.strategy_registry().lineage(a.strategy_id)
                # Owner-local use does not require printing parameters, source or authors.
                fields = ("revision_sha256", "parent_sha256", "source_sha256",
                          "version", "state")
                result = {"schema": 1, "scope": "local_draft_revision_metadata",
                          "strategy_id": a.strategy_id,
                          "revisions": [{key: row[key] for key in fields} for row in chain]}
            elif a.command == "verify-draft":
                result = lab.strategy_registry().compile_draft(a.revision)
                result["diagnostics"] = [
                    {key: item[key] for key in ("code", "line", "column")}
                    for item in result["diagnostics"]
                ]
            elif a.command == "record-intent":
                verified = lab.record_development_intent(a.revision, a.seed_job_id)
                fields = ("strategy_revision_sha256", "development_data_sha256",
                          "development_plan_sha256", "experiment_sha256",
                          "status", "recorded", "new_record")
                result = {key: verified[key] for key in fields}
                result.update(artifacts_rechecked=True, executed=False)
            elif a.command == "verify-intent":
                from experiment_identity import verify_record
                result = verify_record(lab, a.experiment_sha256)
            elif a.command == "inspect-intent":
                result = lab.inspect_development_intent(a.experiment_sha256)
            elif a.command == "list-intents":
                from experiment_identity import list_records
                result = list_records(lab)
            elif a.command in {"backtest-intent", "read-backtest"}:
                from intent_backtest import execute, read_report
                action = execute if a.command == "backtest-intent" else read_report
                result = action(lab, a.experiment_sha256)
                if result is None:
                    raise ValueError("no completed local development evidence")
            elif a.command == "audit-research-boundaries":
                from role_runtime import audit_boundaries
                result = audit_boundaries(lab, a.experiment_sha256)
            elif a.command in {"run-research", "read-research", "export-research"}:
                from research_worker_lease import ResearchWorkerBusy
                from role_runtime import read, run
                action = run if a.command == "run-research" else read
                try:
                    result = action(lab, a.experiment_sha256)
                except ResearchWorkerBusy:
                    p.error("local research worker busy; retry after the current run")
                if a.command == "export-research":
                    from hashlib import sha256
                    body = canonical(result)
                    result = {"body": body, "sha256": sha256(body.encode()).hexdigest()}
            elif a.command in {"draft-research-hypothesis", "read-research-hypothesis"}:
                from research_worker_lease import ResearchWorkerBusy
                from role_runtime import draft_hypothesis, read_hypothesis
                try:
                    if a.command == "draft-research-hypothesis":
                        result = draft_hypothesis(lab, a.experiment_sha256, token_budget=a.token_budget)
                    else:
                        result = read_hypothesis(lab, a.experiment_sha256)
                except ResearchWorkerBusy:
                    p.error("local research worker busy; retry after the current run")
                if result is None:
                    raise ValueError("no offline research hypothesis")
            elif a.command in {"read-market-profile", "export-market-profile"}:
                from role_market_scout import read_profile
                result = read_profile(lab, a.experiment_sha256,
                                      include_witness=a.command == "export-market-profile")
                if result is None:
                    raise ValueError("no closed-bar market profile found")
            elif a.command in {"validate-intent", "read-validation"}:
                from intent_validation import read_validation, validate
                action = validate if a.command == "validate-intent" else read_validation
                result = action(lab, a.experiment_sha256)
                if result is None:
                    raise ValueError("no forward diagnostic found")
            elif a.command == "read-intent":
                from experiment_identity import read_record
                result = read_record(lab, a.experiment_sha256)
                if result is None:
                    raise ValueError("unknown local development intent")
            else:
                result = lab.phase1_capabilities(seed_job_id=a.seed_job_id)
        except (ValueError, FileNotFoundError):
            # Never print submitted identifiers, settings, or artifact paths.
            p.error("local research metadata unavailable")
        print(canonical(result))
    else:
        state=lab.queue.status(a.job_id)
        if a.command=="status":
            print(json.dumps(state,allow_nan=False))
        elif state and state["state"]=="completed":
            print(lab.get(state["result_sha256"]).decode(),end="")
        else:
            p.error("no completed result")


if __name__=="__main__":
    main()
