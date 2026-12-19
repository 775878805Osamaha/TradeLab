"""Bounded, stable Pine v6 ordering of UDT identities by a scalar field."""
from math import isfinite

from pine_collections import PineArray, PineCollectionError
from pine_graph import PineObject


def sort_udt_array(method, receiver, schema, order, selector):
    if type(order) is not str or order not in {"order.ascending", "order.descending"}:
        raise PineCollectionError("invalid array sort order")
    if type(selector) is int and 0 <= selector < len(schema):
        field = schema[selector]
    elif type(selector) is str:
        field = next((field for field in schema if field.name == selector),None)
    else:
        field = None
    if field is None or field.dtype not in {"int","float","string"}:
        raise PineCollectionError("array sort_field requires a declared int, float, or string field")

    keys = []
    for item in receiver._items:
        # An omitted field and a missing object ID are different states.
        if type(item) is not PineObject or item.kind != receiver.element_type or field.name not in item.fields:
            raise PineCollectionError("array sorting requires non-na IDs of one declared UDT")
        value = item.fields[field.name]
        if value is not None:
            compatible = (
                field.dtype == "int" and type(value) is int or
                field.dtype == "float" and type(value) in (int,float) and isfinite(value) or
                field.dtype == "string" and type(value) is str
            )
            if not compatible:
                raise PineCollectionError("invalid scalar in array sort_field")
        keys.append((value is None,0 if value is None else value))

    indices = sorted(range(len(keys)),key=keys.__getitem__,reverse=order=="order.descending")
    if method=="sort_indices":
        return PineArray("int",indices)
    # No mutation occurs until every original element was admitted.
    # Value IDs are intentionally preserved: aliases should see the order
    # change, not independent copies of the records.
    receiver._items[:] = [receiver._items[i] for i in indices]
    return None
