"""Opt-in straight-line numeric bytecode, NEVER used as an acceptance path.

Compilation admits exact syntax leaves and arithmetic only. The VM receives
the current lexical dictionary read-only. It cannot mutate an order, object,
history, script, or checkpoint. Unsupported plans/values fall back to Python.
"""
from contextlib import contextmanager
from math import isfinite
import sys

_MAX_CACHE = 4096
_OPERATORS = frozenset(("+", "-", "*", "/", "%"))
_ABSENT = object()


def _lower(root, version, constants, *, minimum=3):
    bytecode, names, pool = bytearray(), {}, []
    # Explicit work list: limits are relative to the candidate only, never
    # charged against or replacing Pine's own semantic/resource checks.
    pending = [(root, False)]
    nodes = operations = 0
    while pending:
        node, emit = pending.pop()
        if emit:
            bytecode.extend((ord(node.value), 0))
            operations += 1
            continue
        nodes += 1
        if nodes > 96:
            return None
        tag, value = node.tag, node.value
        if tag == "binary" and value in _OPERATORS:
            # v5 has frontend-certified literal division distinct from v6.
            if version == 5 and value == "/":
                return None
            pending.extend(((node, True), (node.args[1], False), (node.args[0], False)))
            continue
        if tag == "unary" and value in ("+", "-"):
            if len(pool) == 48:
                return None
            # The reference's unary +/- is binary(0, value), including
            # its signed-zero behavior. Emit that exact order.
            bytecode.extend((ord("C"), len(pool)))
            pool.append(0)
            pending.extend(((node, True), (node.args[0], False)))
            continue
        if tag == "name":
            if "." in value or value in constants:
                return None
            index = names.setdefault(value, len(names))
            if index >= 48:
                return None
            bytecode.extend((ord("L"), index))
            continue
        if tag == "number":
            try:
                value = int(value) if value.isdigit() else float(value)
            except ValueError:
                return None
        elif tag != "lit":
            return None
        if (len(pool) == 48 or not (value is None
                or type(value) is int and -(1 << 63) <= value < 1 << 63
                or type(value) is float and isfinite(value))):
            return None
        bytecode.extend((ord("C"), len(pool)))
        pool.append(value)
    if operations < minimum or len(bytecode) > 192:
        return None
    # Validate VM stack size before calling the checked native entrypoint;
    # deeply right-nested legal Pine simply uses its normal evaluator.
    depth = 0
    for op in bytecode[::2]:
        depth += 1 if op in (ord("L"), ord("C")) else -1
        if depth > 32:
            return None
    return bytes(bytecode), tuple(names), tuple(pool)


def _batch_plans(statements, v5, constants, make_plan):
    """Tile contiguous unique explicitly typed top-level assignments.

    Each shadow value is visible to later expressions in its batch. The VM
    produces a tentative output tuple only; the Python block spends each
    statement and performs every normal binding with that output, in order.
    """
    start = 0
    plans = {}
    while start < len(statements):
        code, names, pool, targets = bytearray(), {}, [], {}
        total_ops = 0
        for stmt in statements[start:start + 8]:
            if (stmt.mode != "=" or stmt.dtype not in ("int", "float")
                    or "." in stmt.name or stmt.name in targets or stmt.name in constants):
                break
            lowered = _lower(stmt.expr, 5 if v5 else 6, constants, minimum=0)
            if lowered is None:
                break
            raw, incoming, literals = lowered
            live_names = frozenset(names)
            slots = [names.setdefault(name, len(names)) for name in (*incoming, stmt.name)]
            if len(names) > 48 or len(pool) + len(literals) > 48 or len(code) + len(raw) + 2 > 192:
                # This incomplete candidate must not affect the prefix plan.
                for name in tuple(names):
                    if name not in live_names:
                        names.pop(name)
                break
            pool_start = len(pool)
            for op, pos in zip(raw[::2], raw[1::2]):
                if op == ord("L"):
                    pos = slots[pos]
                elif op == ord("C"):
                    pos += pool_start
                else:
                    total_ops += 1
                code.extend((op, pos))
            pool.extend(literals)
            targets[stmt.name] = stmt.dtype
            code.extend((ord("I") if stmt.dtype == "int" else ord("F"), slots[-1]))
        end = start + len(targets)
        if len(targets) >= 2 and total_ops >= 4:
            plan = make_plan(bytes(code), tuple(names), tuple(pool))
            if plan is not NotImplemented:
                plans[start] = (end, tuple(targets.items()), plan, total_ops)
                start = end
                continue
        start += 1
    return plans


@contextmanager
def native_scalar_experiment(module, *, use_batches=False):
    import pine_runtime

    if hasattr(sys, "_is_gil_enabled") and not sys._is_gil_enabled():
        raise RuntimeError("NATIVE_SCALAR_REQUIRES_GIL")
    if pine_runtime._native_scalar is not None:
        raise RuntimeError("NATIVE_SCALAR_ALREADY_ACTIVE")
    cache, programs = {}, {}
    counts = {"batch_plans": 0, "native_batches": 0, "native_statements": 0,
              "batch_fallbacks": 0, "plans": 0, "native_blocks": 0, "native_operations": 0,
              "value_fallbacks": 0, "uncompiled_shapes": 0}
    make_plan, execute = module.make_plan, module.execute
    names = (pine_runtime._EXPRESSION_NAMES_V5, pine_runtime._EXPRESSION_NAMES_V6)

    def scalar(expr, current, v5):
        key = (id(expr), v5)
        row = cache.get(key, _ABSENT)
        if row is _ABSENT:
            if len(cache) == _MAX_CACHE:
                # Tables own their source identities; dropping the table
                # never changes any runtime or evaluation.
                cache.clear()
            plan = _lower(expr, 5 if v5 else 6, names[0 if v5 else 1])
            compiled = make_plan(*plan) if plan is not None else NotImplemented
            ops = sum(op not in (ord("L"), ord("C")) for op in plan[0][::2]) if plan else 0
            row = cache[key] = (expr, compiled, ops)
            counts["plans" if compiled is not NotImplemented else "uncompiled_shapes"] += 1
        if row[1] is NotImplemented:
            return NotImplemented
        result = execute(row[1], current)
        if result is NotImplemented:
            counts["value_fallbacks"] += 1
        else:
            counts["native_blocks"] += 1
            counts["native_operations"] += row[2]
        return result

    def plans(statements, v5):
        key = id(statements), v5
        record = programs.get(key)
        if record is None:
            if len(programs) >= 64:
                programs.clear()
            rows = _batch_plans(statements, v5, names[0 if v5 else 1], make_plan)
            counts["batch_plans"] += len(rows)
            record = programs[key] = (statements, rows)
        return record[1]

    def batch(row, current, types, remaining):
        _, targets, plan, ops = row
        if remaining < len(targets) or any(types.get(k, v) != v for k, v in targets):
            counts["batch_fallbacks"] += 1
            return NotImplemented
        output = execute(plan, current)
        if output is NotImplemented:
            counts["batch_fallbacks"] += 1
            return output
        counts["native_batches"] += 1
        counts["native_statements"] += len(output)
        counts["native_operations"] += ops
        return output

    pine_runtime._native_scalar = scalar
    if use_batches:
        pine_runtime._native_scalar_batch = (plans, batch)
    try:
        yield counts
    finally:
        pine_runtime._native_scalar = None
        pine_runtime._native_scalar_batch = None
        cache.clear()
        programs.clear()
