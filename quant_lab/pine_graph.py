"""Alias-preserving snapshots for Pine user-defined records."""
from copy import deepcopy
from dataclasses import dataclass

_ATOMIC = frozenset((int, float, str, bool, type(None)))
_MISSING = object()


def _snapshot_fields(fields, memo):
    key = id(fields)
    previous = memo.get(key, _MISSING)
    if previous is not _MISSING:
        return previous
    if type(fields) is not dict or any(type(name) is not str for name in fields):
        return deepcopy(fields, memo)
    out = {}
    memo[key] = out
    memo.setdefault(id(memo), []).append(fields)
    for name, value in fields.items():
        out[name] = value if type(value) in _ATOMIC else deepcopy(value, memo)
    return out


@dataclass(eq=False)
class PineObject:
    """Mutable Pine record. Snapshots use a memo shared with surrounding arrays."""

    kind: str
    fields: dict

    def __deepcopy__(self, memo):
        cls = type(self)
        out = cls.__new__(cls)
        memo[id(self)] = out
        state = self.__dict__
        key = id(state)
        saved = memo.get(key, _MISSING)
        if saved is not _MISSING:
            out.__dict__ = saved
        elif (cls is PineObject and len(state) == 2 and type(self.kind) is str
              and self.fields is not state):
            # Register before descending: cycles may pass through the record,
            # an array, and any of the explicitly aliased root dictionaries.
            new_state = {}
            memo[key] = new_state
            memo.setdefault(id(memo), []).append(state)
            out.__dict__ = new_state
            out.kind = self.kind
            out.fields = _snapshot_fields(self.fields, memo)
        else:
            out.__dict__ = deepcopy(state, memo)
        if cls is not PineObject:
            from types import MemberDescriptorType
            for base in cls.__mro__:
                for entry in vars(base).values():
                    if isinstance(entry, MemberDescriptorType):
                        try:
                            value = entry.__get__(self, cls)
                        except AttributeError:
                            continue
                        entry.__set__(out, deepcopy(value, memo))
        return out
