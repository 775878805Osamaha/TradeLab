"""First fail-closed frontend for a bounded, model-independent Pine v6 subset."""
from __future__ import annotations

from dataclasses import dataclass
import re

from pine_ta import TA_NAMES


class PineError(ValueError):
    """Source-positioned reject, never a successfully executed unknown construct."""


@dataclass(frozen=True)
class Token:
    kind: str
    value: str
    line: int
    column: int

    def error(self, message):
        return PineError(f"{self.line}:{self.column}: {message}")


@dataclass(frozen=True)
class Expr:
    token: Token
    tag: str
    value: object = None
    args: tuple[Expr, ...] = ()


@dataclass(frozen=True)
class Stmt:
    token: Token
    expr: Expr
    name: str | None = None
    mode: str = ""
    dtype: str | None = None
    body: tuple[Stmt, ...] = ()
    alternative: tuple[Stmt, ...] = ()


@dataclass(frozen=True)
class Program:
    statements: tuple[Stmt, ...]
    indicator_options: tuple[tuple[str, str | bool | int], ...]
    types: tuple[Stmt, ...] = ()


MAX_BYTES = 131072
TOKEN = re.compile(
    r'''(?P<space>[ \t]+)|(?P<comment>//.*)|(?P<str>"(?:\\["\\nrt]|[^"\\])*"|'(?:\\['\\nrt]|[^'\\])*')'''
    r'|(?P<num>(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?)'
    r'|(?P<id>[A-Za-z_][A-Za-z_0-9]*(?:\.[A-Za-z_][A-Za-z_0-9]*)*)'
    r'|(?P<op>:=|\+=|-=|\*=|/=|%=|==|!=|<=|>=|[+\-*/%<>=?:,()\[\]])'
)
PREC = {"or": 1, "and": 2, "==": 3, "!=": 3, "<": 4, "<=": 4, ">": 4, ">=": 4,
        "+": 5, "-": 5, "*": 6, "/": 6, "%": 6}
TYPES = {"int", "float", "bool", "string"}
INDICATOR_OPTIONS = {"title": str, "shorttitle": str, "overlay": bool,
                     "max_boxes_count": int, "max_lines_count": int, "max_labels_count": int}
NATIVE = {"indicator": (1, len(INDICATOR_OPTIONS)), "plot": (1, 2), "log.info": (1, 1),
          "na": (1, 1), "nz": (1, 2), "math.abs": (1, 1),
          "math.min": (2, 2), "math.max": (2, 2)}
BUILTINS = {"open", "high", "low", "close", "volume", "time", "time_close", "bar_index",
            "barstate.isfirst", "barstate.isnew", "barstate.isconfirmed",
            "barstate.ishistory", "barstate.isrealtime"}


def lex(source):
    if not isinstance(source, str) or len(source.encode("utf-8")) > MAX_BYTES:
        raise PineError("expected source text of at most 128 KiB")
    lines = source.splitlines()
    directives = [(i, s.strip()) for i, s in enumerate(lines, 1)
                  if re.match(r"^\s*//\s*@version\b", s)]
    if len(directives) != 1 or directives[0][1] != "//@version=6":
        raise PineError("exactly one //@version=6 directive is required")
    logical = []
    brackets = []
    initial = 0
    for i, line in enumerate(lines, 1):
        if not line.strip() or line.lstrip().startswith("//"):
            continue
        if i < directives[0][0]:
            raise PineError(f"{i}:1: code before version directive")
        if not logical:
            prefix = re.match(r"^[ \t]*", line).group()
            if " " in prefix and "\t" in prefix:
                raise PineError(f"{i}:1: mixed block indentation")
            width = len(prefix.expandtabs(4))
            if width % 4:
                raise PineError(f"{i}:1: expected four-space indentation")
            initial = width // 4
            if initial > 16:
                raise PineError(f"{i}:1: block exceeds nesting limit")
        offset = 0
        while offset < len(line):
            match = TOKEN.match(line, offset)
            if not match:
                raise PineError(f"{i}:{offset + 1}: unsupported token")
            kind, value = match.lastgroup, match.group()
            if kind == "comment":
                break
            if kind != "space":
                token = Token(kind, value, i, offset + 1)
                if value in {"(", "["}:
                    brackets.append(value)
                elif value in {")", "]"}:
                    if not brackets or brackets.pop() != {")": "(", "]": "["}[value]:
                        raise token.error("unmatched closing delimiter")
                logical.append(token)
                if len(logical) > 256:
                    raise token.error("statement exceeds token limit")
            offset = match.end()
        if not brackets:
            yield initial, logical + [Token("eof", "", i, len(line) + 1)]
            logical = []
    if logical:
        raise logical[-1].error("unclosed delimiter")


class Parser:
    def __init__(self, tokens):
        self.tokens, self.i = tokens, 0

    @property
    def cur(self):
        return self.tokens[self.i]

    def take(self, value=None):
        token = self.cur
        if token.kind == "eof" or (value is not None and token.value != value):
            raise token.error(f"expected {value or 'expression'}")
        self.i += 1
        return token

    def expr(self, minimum=0, depth=0):
        if depth > 32:
            raise self.cur.error("expression exceeds nesting limit")
        t = self.take()
        if t.value in {"-", "+", "not"}:
            x = Expr(t, "unary", t.value, (self.expr(7, depth + 1),))
        elif t.value == "(":
            x = self.expr(0, depth + 1)
            self.take(")")
        elif t.kind == "num":
            x = Expr(t, "number", t.value)
        elif t.kind == "str":
            value = re.sub(r"""\\(["'\\nrt])""",
                           lambda m: {"n": "\n", "r": "\r", "t": "\t"}.get(m[1], m[1]), t.value[1:-1])
            x = Expr(t, "lit", value)
        elif t.kind == "id":
            if t.value.startswith(("map.", "matrix.")):
                raise t.error("maps and matrices are not yet implemented")
            factory_type = None
            if t.value == "array.new" and self.cur.value == "<":
                self.take("<")
                factory_type = self.parse_type()
                self.take(">")
            if self.cur.value == "(":
                self.take("(")
                args = []
                if self.cur.value != ")":
                    while True:
                        if (self.cur.kind == "id" and self.tokens[self.i + 1].value == "="):
                            k = self.take()
                            self.take("=")
                            args.append(Expr(k, "kw", k.value, (self.expr(0, depth + 1),)))
                        else:
                            args.append(self.expr(0, depth + 1))
                        if self.cur.value != ",":
                            break
                        self.take(",")
                self.take(")")
                x = Expr(t, "array_ctor" if factory_type else "call",
                         factory_type or t.value, tuple(args))
            elif t.value in {"true", "false", "na"}:
                x = Expr(t, "lit", {"true": True, "false": False, "na": None}[t.value])
            else:
                x = Expr(t, "name", t.value)
        else:
            raise t.error("expected literal, identifier or parenthesized expression")
        while True:
            op = self.cur
            if op.value == "[":
                if x.tag != "name":
                    raise op.error("history supports only named series")
                self.take("[")
                index = self.expr(0, depth + 1)
                self.take("]")
                if index.tag == "number" and re.fullmatch(r"[0-9]{1,4}", index.value):
                    n = int(index.value)
                    if n > 5000:
                        raise index.token.error("history exceeds 5000 bars")
                    x = Expr(op, "history", (x.value, n))
                elif index.tag in {"number", "unary"}:
                    raise index.token.error("history requires a nonnegative integer offset")
                else:
                    x = Expr(op, "dynamic_history", x.value, (index,))
            elif minimum == 0 and op.value == "?":
                self.take("?")
                yes = self.expr(0, depth + 1)
                self.take(":")
                no = self.expr(0, depth + 1)
                x = Expr(op, "choice", None, (x, yes, no))
            elif op.value in PREC and PREC[op.value] >= minimum:
                self.take()
                x = Expr(op, "binary", op.value, (x, self.expr(PREC[op.value] + 1, depth + 1)))
            else:
                return x

    def parse_type(self, depth=0):
        t = self.take()
        if depth > 4:
            raise t.error("array type exceeds nesting limit")
        if t.value == "array":
            self.take("<")
            child = self.parse_type(depth + 1)
            self.take(">")
            return f"array<{child}>"
        if t.kind != "id" or "." in t.value:
            raise t.error("expected a type name")
        return t.value

    def statement(self):
        start = self.cur
        if start.value in {"method", "import", "switch"}:
            raise start.error(f"unsupported statement: {start.value}")
        if start.value == "type":
            self.take()
            name = self.take()
            if name.kind != "id" or "." in name.value or self.cur.kind != "eof":
                raise name.error("type requires an unqualified name")
            return Stmt(start, Expr(name,"lit",name.value), mode="type")
        if start.value in {"if", "while", "else", "for", "break", "continue"}:
            self.take()
            if start.value in {"else", "break", "continue"}:
                expr = Expr(start, "lit")
            elif start.value == "for":
                def loop_name():
                    name = self.take()
                    if name.kind != "id" or "." in name.value or name.value in {"true","false","na"}:
                        raise name.error("expected loop identifier")
                    return name.value
                if self.cur.value == "[":
                    self.take("[")
                    keys = [loop_name()]
                    self.take(",")
                    keys.append(loop_name())
                    self.take("]")
                else:
                    keys = [loop_name()]
                if self.cur.value == "in":
                    self.take("in")
                    expr = Expr(start,"for_in",tuple(keys),(self.expr(),))
                else:
                    if len(keys) != 1:
                        raise start.error("indexed loop requires for-in")
                    self.take("=")
                    lower = self.expr()
                    self.take("to")
                    upper = self.expr()
                    step = Expr(start, "number", "1")
                    if self.cur.value == "by":
                        self.take("by")
                        step = self.expr()
                    expr = Expr(start, "for", keys[0], (lower, upper, step))
            else:
                expr = self.expr()
            if self.cur.kind != "eof":
                raise self.cur.error("unsupported control-flow syntax")
            return Stmt(start, expr, mode=start.value)
        mode = ""
        dtype = None
        if self.cur.value in {"var", "varip", "const"}:
            mode = self.take().value
        if (self.cur.value in TYPES or self.cur.value == "array" and self.tokens[self.i+1].value == "<"
                or self.cur.kind == "id" and self.tokens[self.i+1].kind == "id"):
            dtype = self.parse_type()
        if mode == "const" and dtype is None:
            raise start.error("const requires an explicit scalar type")
        if mode or dtype or (self.cur.kind == "id" and self.tokens[self.i + 1].value in
                             {"=", ":=", "+=", "-=", "*=", "/=", "%="}):
            name = self.take()
            if name.kind != "id":
                raise name.error("expected an identifier")
            op = self.take()
            if op.value not in {"=", ":=", "+=", "-=", "*=", "/=", "%="}:
                raise op.error("expected assignment")
            if "." in name.value and (mode or dtype or op.value == "="):
                raise name.error("field updates require reassignment")
            if (mode or dtype) and op.value != "=":
                raise op.error("typed and persistent declarations require =")
            result = Stmt(start, self.expr(), name.value, mode or op.value, dtype)
        else:
            result = Stmt(start, self.expr())
        if self.cur.kind != "eof":
            raise self.cur.error("unsupported or trailing syntax")
        return result


def indicator_options(expr):
    """Read declaration metadata; drawing limits do not enable drawing support."""
    result = {}
    named = False
    for i, arg in enumerate(expr.args):
        if arg.tag == "kw":
            named = True
            name, literal = arg.value, arg.args[0]
        elif i < 3 and not named:
            name, literal = tuple(INDICATOR_OPTIONS)[i], arg
        else:
            raise arg.token.error("unexpected positional indicator argument")
        expected = INDICATOR_OPTIONS.get(name)
        if name in result or expected is None:
            raise arg.token.error(f"duplicate or unsupported indicator option: {name}")
        if expected is int:
            if (literal.tag != "number" or not literal.value.isdigit()
                    or not 1 <= int(literal.value) <= 500):
                raise arg.token.error(f"{name} requires an integer literal in [1, 500]")
            value = int(literal.value)
        elif literal.tag != "lit" or type(literal.value) is not expected:
            raise arg.token.error(f"{name} requires a {expected.__name__} literal")
        else:
            value = literal.value
        result[name] = value
    if "title" not in result or not result["title"]:
        raise expr.token.error("nonempty indicator title required")
    return tuple(result.items())


def compile_pine(source):
    """Reject unknown syntax, identifiers, and calls before any bar is run."""
    from dataclasses import replace
    from pine_collections import ARRAY_METHODS, ARRAY_FACTORIES
    lines = list(lex(source))
    if len(lines) > 256:
        raise PineError("program exceeds 256 logical statements")
    def block(i, indent):
        body = []
        while i < len(lines) and lines[i][0] >= indent:
            level, line = lines[i]
            if level != indent:
                raise line[0].error("unexpected indentation")
            statement = Parser(line).statement()
            i += 1
            if statement.mode == "else":
                raise statement.token.error("else requires a preceding if")
            if statement.mode == "type":
                fields = []
                while i < len(lines) and lines[i][0] == indent + 1:
                    parser = Parser(lines[i][1])
                    token = parser.cur
                    if token.value == "varip":
                        raise token.error("varip field persistence is not implemented")
                    dtype = parser.parse_type()
                    name = parser.take()
                    if name.kind != "id" or "." in name.value:
                        raise name.error("expected a field name")
                    default = Expr(token,"lit",False if dtype == "bool" else None)
                    if parser.cur.kind != "eof":
                        parser.take("=")
                        default = parser.expr()
                        if parser.cur.kind != "eof":
                            raise parser.cur.error("unsupported field suffix")
                    fields.append(Stmt(token,default,name.value,dtype=dtype))
                    i += 1
                if not fields:
                    raise statement.token.error("type requires indented fields")
                statement = replace(statement,body=tuple(fields))
            if statement.mode in {"if", "while", "for"}:
                if i == len(lines) or lines[i][0] != indent+1:
                    raise statement.token.error("expected an indented body")
                nested, i = block(i, indent+1)
                alternate = ()
                if (statement.mode == "if" and i < len(lines) and lines[i][0] == indent
                        and lines[i][1][0].value == "else"):
                    Parser(lines[i][1]).statement()
                    i += 1
                    if i == len(lines) or lines[i][0] != indent+1:
                        raise statement.token.error("expected an indented else body")
                    alternate, i = block(i, indent+1)
                statement = replace(statement, body=nested, alternative=alternate)
            body.append(statement)
        return tuple(body), i
    statements, _ = block(0, 0)
    declared = set(BUILTINS)
    constants = set()
    types = {}
    def supported_type(dtype, allow_array=True):
        if dtype is None:
            return True
        if allow_array and dtype.startswith("array<"):
            return supported_type(dtype[6:-1], False)
        return dtype in TYPES or dtype in types
    if not statements or (statements[0].name is not None or statements[0].expr.tag != "call"
                          or statements[0].expr.value != "indicator"):
        raise PineError("first executable statement must be indicator(...)")

    def array_call(name, visible):
        if name.startswith("array."):
            name = name[6:]
            return name in ARRAY_METHODS or name in ARRAY_FACTORIES
        if "." in name:
            receiver, method = name.rsplit(".", 1)
            return receiver.split(".",1)[0] in visible and method in ARRAY_METHODS
        return False

    def check(expr, visible, root=False, regular=True):
        if expr.tag in {"name", "history", "dynamic_history"}:
            name = expr.value[0] if expr.tag == "history" else expr.value
            field = expr.tag == "name" and "." in name and name.split(".",1)[0] in visible
            if name not in visible and not field:
                raise expr.token.error(f"unresolved identifier: {name}")
            if expr.tag != "name" and name not in declared:
                raise expr.token.error("history of block-local bindings is not implemented")
        if expr.tag == "call":
            bounds = NATIVE.get(expr.value)
            ctor = expr.value.endswith(".new") and expr.value[:-4] in types
            ta = expr.value.startswith("ta.") and expr.value[3:] in TA_NAMES
            if ta and not regular:
                raise expr.token.error("TA calls must run on every bar in this subset")
            if bounds is None and not ctor and not ta and not array_call(expr.value, visible):
                raise expr.token.error(f"unsupported function: {expr.value}")
            if bounds is not None and not bounds[0] <= len(expr.args) <= bounds[1]:
                raise expr.token.error(f"unsupported arity for {expr.value}")
            if expr.value != "indicator" and not ctor and any(a.tag == "kw" for a in expr.args):
                raise expr.token.error(f"named arguments unsupported for {expr.value}")
            if not root and expr.value in {"indicator", "plot"}:
                raise expr.token.error(f"{expr.value} must be a top-level statement")
        if expr.tag == "array_ctor" and not supported_type(expr.value, False):
            raise expr.token.error("unsupported array element type")
        for i, arg in enumerate(expr.args):
            lazy = expr.tag == "choice" and i > 0 or expr.tag == "binary" and expr.value in {"and","or"} and i == 1
            check(arg, visible, regular=regular and not lazy)

    def constant(expr):
        return (expr.tag in {"lit", "number"}
                or expr.tag == "name" and expr.value in constants
                or expr.tag in {"unary", "binary", "choice"} and all(map(constant, expr.args)))

    def validate(body, visible, local=False, loop=False, read_only=frozenset()):
        for i, stmt in enumerate(body):
            if stmt.mode == "type":
                name = stmt.expr.value
                if local or name in types or name in TYPES or name in visible:
                    raise stmt.token.error("type must be a distinct top-level declaration")
                types[name] = stmt
                names = set()
                for field in stmt.body:
                    if field.name in names or not supported_type(field.dtype):
                        raise field.token.error("duplicate or unsupported field type")
                    if not constant(field.expr):
                        raise field.token.error("field default must be a constant expression")
                    names.add(field.name)
                continue
            if stmt.mode in {"break", "continue"}:
                if not loop:
                    raise stmt.token.error(f"{stmt.mode} outside loop")
                continue
            check(stmt.expr, visible, root=stmt.name is None and not local,
                  regular=not local and stmt.mode not in {"while","for","var","varip","const"})
            if stmt.mode in {"if", "while", "for"}:
                child = set(visible)
                readonly = read_only
                if stmt.mode == "for":
                    keys = (stmt.expr.value,) if stmt.expr.tag == "for" else stmt.expr.value
                    if len(set(keys)) != len(keys) or any(k in child for k in keys):
                        raise stmt.token.error("loop counter shadowing is not implemented")
                    child.update(keys)
                    readonly = read_only | set(keys)
                validate(stmt.body, child, True, loop or stmt.mode in {"while", "for"}, readonly)
                validate(stmt.alternative, set(visible), True, loop, read_only)
            elif stmt.name is None:
                if (stmt.expr.tag != "call" or stmt.expr.value not in {"indicator", "plot", "log.info"}
                        and not array_call(stmt.expr.value, visible)):
                    raise stmt.token.error("expected an indicator, plot, log, collection call, or assignment")
                if i and stmt.expr.value == "indicator":
                    raise stmt.token.error("duplicate indicator declaration")
            elif stmt.mode in {"=", "var", "varip", "const"}:
                if not supported_type(stmt.dtype):
                    raise stmt.token.error(f"unsupported type: {stmt.dtype}")
                if stmt.name in visible or stmt.name in types:
                    raise stmt.token.error(f"duplicate declaration or unsupported shadowing: {stmt.name}")
                if stmt.name in {"na", "true", "false", "var", "varip", "if", "for", "while", "else",
                                 "switch", "and", "or", "not", "type", "method", "import", "const",
                                 "break", "continue", "to", "by"} | TYPES:
                    raise stmt.token.error(f"reserved variable name: {stmt.name}")
                if local and stmt.mode != "=":
                    raise stmt.token.error("block-local persistent declarations are not implemented")
                if stmt.mode == "const":
                    if not constant(stmt.expr):
                        raise stmt.token.error("const initializer cannot depend on runtime values")
                    constants.add(stmt.name)
                visible.add(stmt.name)
            elif "." in stmt.name:
                base = stmt.name.split(".",1)[0]
                if base not in visible or base in BUILTINS or base in read_only or base in constants:
                    raise stmt.token.error("invalid field receiver")
            elif stmt.name in constants or stmt.name in read_only:
                raise stmt.token.error(f"cannot reassign read-only variable: {stmt.name}")
            elif stmt.name not in visible or stmt.name in BUILTINS:
                raise stmt.token.error(f"cannot reassign undeclared or built-in variable: {stmt.name}")
    validate(statements, declared)
    return Program(tuple(statements), indicator_options(statements[0].expr), tuple(types.values()))
