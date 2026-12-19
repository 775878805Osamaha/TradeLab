"""Opt-in guarded numeric bytecode, NEVER used as an acceptance path.

The opt-in supports bounded lazy ternaries, exact comparisons and lexical batches. The VM receives
the current lexical dictionary read-only. It cannot mutate an order, object,
history, script, or checkpoint. Unsupported plans/values fall back to Python.
"""
from contextlib import contextmanager
from math import isfinite
import sys

_MAX_CACHE = 4096
_OPERATORS = frozenset(("+", "-", "*", "/", "%"))
_ABSENT = object()
_COMPARISONS = {">": ">", "<": "<", ">=": "g", "<=": "l", "==": "e", "!=": "n"}
_BRANCHES = frozenset(map(ord, "?~J"))


def _lower(root, version, constants, *, minimum=3, control_flow=False, logic=False, divisions=None):
    if control_flow:
        return _lower_control(root, version, constants, minimum, logic, divisions)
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


def _lower_control(root, version, constants, minimum, logic=False, divisions=None):
    """Compile pure expression trees to an acyclic, stack-checked subplan.

    Offsets are local instruction numbers. Nothing in an unselected branch is
    loaded or evaluated. Only exact supported value types enter this lane.
    """
    code, names, pool = bytearray(), {}, []
    nodes = operations = 0

    def emit(op, operand=0):
        if len(code) >= 192:
            raise ValueError
        code.extend((ord(op), operand))
        return len(code) - 1

    def literal(value):
        if len(pool) >= 48 or not (
            value is None or type(value) is bool
            or type(value) is int and -(1 << 63) <= value < 1 << 63
            or type(value) is float and isfinite(value)
        ):
            raise ValueError
        emit("C", len(pool))
        pool.append(value)

    def walk(node, depth=0):
        nonlocal nodes, operations
        nodes += 1
        if nodes > 96 or depth > 24:
            raise ValueError
        tag, value = node.tag, node.value
        if tag == "choice":
            condition, yes, no = node.args
            walk(condition, depth + 1)
            jump_if = emit("~" if version == 5 else "?")
            walk(yes, depth + 1)
            jump_end = emit("J")
            code[jump_if] = len(code) // 2
            walk(no, depth + 1)
            code[jump_end] = len(code) // 2
            return
        if logic and version == 6 and tag == "binary" and value in {"and", "or"}:
            # Only v6 short-circuits. v5 eager logic remains with Python.
            walk(node.args[0], depth + 1)
            jump_if_false = emit("?")
            if value == "and":
                walk(node.args[1], depth + 1)
                emit("B")  # require a Python-equivalent v6 boolean
            else:
                literal(True)
            jump_end = emit("J")
            code[jump_if_false] = len(code) // 2
            if value == "and":
                literal(False)
            else:
                walk(node.args[1], depth + 1)
                emit("B")
            code[jump_end] = len(code) // 2
            operations += 1
            return
        if logic and version == 6 and tag == "unary" and value == "not":
            walk(node.args[0], depth + 1)
            emit("!")
            operations += 1
            return
        if tag == "binary" and (value in _OPERATORS or value in _COMPARISONS):
            op = _COMPARISONS.get(value, value)
            if version == 5 and value == "/":
                if divisions is None:
                    raise ValueError
                # Only the owning Program's frontend certificate can grant v5
                # constant integer truncation; other sites remain ordinary division.
                if (node.token.line, node.token.column) in divisions:
                    op = "D"
            walk(node.args[0], depth + 1)
            walk(node.args[1], depth + 1)
            emit(op)
            operations += 1
            return
        if tag == "unary" and value in ("+", "-"):
            literal(0)
            walk(node.args[0], depth + 1)
            emit(value)
            operations += 1
            return
        if tag == "name":
            if "." in value or value in constants:
                raise ValueError
            slot = names.setdefault(value, len(names))
            if slot >= 48:
                raise ValueError
            emit("L", slot)
            return
        if tag == "number":
            value = int(value) if value.isdigit() else float(value)
        elif tag != "lit":
            raise ValueError
        literal(value)

    try:
        walk(root)
    except ValueError:
        return None
    return (bytes(code), tuple(names), tuple(pool)) if operations >= minimum else None


def _batch_plans(statements, v5, constants, make_plan, *, control_flow=False, logic=False, divisions=None):
    """Tile contiguous unique explicitly typed declarations in one block.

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
            lowered = _lower(stmt.expr, 5 if v5 else 6, constants, minimum=0,
                             control_flow=control_flow, logic=logic, divisions=divisions)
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
            instruction_start = len(code) // 2
            for op, pos in zip(raw[::2], raw[1::2]):
                if op == ord("L"):
                    pos = slots[pos]
                elif op == ord("C"):
                    pos += pool_start
                elif op in _BRANCHES:
                    pos += instruction_start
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
                plans[start] = (end, tuple(targets.items()), plan, total_ops,
                                any(op in _BRANCHES for op in code[::2]))
                start = end
                continue
        start += 1
    return plans


@contextmanager
def native_scalar_experiment(module, *, use_batches=False, use_control_flow=False,
                             use_local_batches=False, use_v5_division=False):
    import pine_runtime

    if use_control_flow and not use_batches:
        raise ValueError("NATIVE_CONTROL_FLOW_REQUIRES_BATCHES")

    if use_v5_division and not use_control_flow:
        raise ValueError("NATIVE_V5_DIVISION_REQUIRES_CONTROL_FLOW")

    if use_local_batches and not use_batches:
        raise ValueError("NATIVE_LOCAL_BATCHES_REQUIRE_BATCHES")

    if hasattr(sys, "_is_gil_enabled") and not sys._is_gil_enabled():
        raise RuntimeError("NATIVE_SCALAR_REQUIRES_GIL")
    if pine_runtime._native_scalar is not None:
        raise RuntimeError("NATIVE_SCALAR_ALREADY_ACTIVE")
    cache, programs = {}, {}
    counts = {"batch_plans": 0, "native_batches": 0, "native_statements": 0,
              "batch_fallbacks": 0, "plans": 0, "native_blocks": 0, "native_operations": 0,
              "value_fallbacks": 0, "uncompiled_shapes": 0}
    if use_control_flow:
        counts.update(native_control_flow_batches=0, native_control_flow_static_operations=0)
    if use_local_batches:
        counts["native_local_batches"] = 0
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

    def plans(statements, v5, certified):
        divisions = certified if v5 and use_v5_division else None
        key = id(statements), v5, divisions
        record = programs.get(key)
        if record is None:
            if len(programs) >= 64:
                programs.clear()
            rows = _batch_plans(statements, v5, names[0 if v5 else 1], make_plan,
                                control_flow=use_control_flow, logic=use_local_batches, divisions=divisions)
            counts["batch_plans"] += len(rows)
            record = programs[key] = (statements, rows)
        return record[1]

    def batch(row, current, types, remaining, local):
        _, targets, plan, ops, has_flow = row
        # A local declaration reads the enclosing values before establishing a
        # new typed binding; the outer dtype does not constrain the new one.
        if remaining < len(targets) or (not local and
                any(types.get(k, v) != v for k, v in targets)):
            counts["batch_fallbacks"] += 1
            return NotImplemented
        output = execute(plan, current)
        if output is NotImplemented:
            counts["batch_fallbacks"] += 1
            return output
        counts["native_batches"] += 1
        counts["native_statements"] += len(output)
        if local:
            counts["native_local_batches"] += 1
        if has_flow:
            counts["native_control_flow_batches"] += 1
            # Untaken branches are included in this static count.
            counts["native_control_flow_static_operations"] += ops
        else:
            counts["native_operations"] += ops
        return output

    pine_runtime._native_scalar = scalar
    if use_batches:
        pine_runtime._native_scalar_batch = (plans, batch, use_local_batches)
    try:
        yield counts
    finally:
        pine_runtime._native_scalar = None
        pine_runtime._native_scalar_batch = None
        cache.clear()
        programs.clear()
