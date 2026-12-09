"""First fail-closed frontend for a bounded, model-independent Pine v6 subset."""
from __future__ import annotations

from dataclasses import dataclass
import re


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


@dataclass(frozen=True)
class Program:
    statements: tuple[Stmt, ...]
    indicator_options: tuple[tuple[str, str | bool | int], ...]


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
    for i, line in enumerate(lines, 1):
        if not line.strip() or line.lstrip().startswith("//"):
            continue
        if i < directives[0][0]:
            raise PineError(f"{i}:1: code before version directive")
        if line[0].isspace():
            raise PineError(f"{i}:1: local blocks and wrapped statements are not supported")
        tokens = []
        offset = 0
        while offset < len(line):
            match = TOKEN.match(line, offset)
            if not match:
                raise PineError(f"{i}:{offset + 1}: unsupported token")
            kind = match.lastgroup
            if kind == "comment":
                break
            if kind != "space":
                tokens.append(Token(kind, match.group(), i, offset + 1))
            offset = match.end()
            if len(tokens) > 256:
                raise PineError(f"{i}:1: statement exceeds token limit")
        yield tokens + [Token("eof", "", i, len(line) + 1)]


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
            if t.value.startswith(("array.", "map.", "matrix.")):
                raise t.error("collections are not yet implemented")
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
                x = Expr(t, "call", t.value, tuple(args))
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
                index = self.take()
                if index.kind != "num" or not index.value.isascii() or not index.value.isdigit():
                    raise index.error("history requires a nonnegative literal integer")
                if int(index.value) > 5000:
                    raise index.error("history exceeds 5000 bars")
                self.take("]")
                x = Expr(op, "history", (x.value, int(index.value)))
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

    def statement(self):
        start = self.cur
        if start.value in {"type", "method", "import", "if", "for", "while", "switch"}:
            raise start.error(f"unsupported statement: {start.value}")
        mode = ""
        dtype = None
        if self.cur.value in {"var", "varip", "const"}:
            mode = self.take().value
        if self.cur.value in TYPES:
            dtype = self.take().value
        if mode == "const" and dtype is None:
            raise start.error("const requires an explicit scalar type")
        if mode or dtype or (self.cur.kind == "id" and self.tokens[self.i + 1].value in
                             {"=", ":=", "+=", "-=", "*=", "/=", "%="}):
            name = self.take()
            if name.kind != "id" or "." in name.value:
                raise name.error("expected a variable identifier")
            op = self.take()
            if op.value not in {"=", ":=", "+=", "-=", "*=", "/=", "%="}:
                raise op.error("expected assignment")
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
    statements = []
    for line in lex(source):
        if len(statements) >= 256:
            raise line[0].error("program exceeds 256 top-level statements")
        statements.append(Parser(line).statement())
    declared = set(BUILTINS)
    constants = set()
    if not statements or (statements[0].name is not None or statements[0].expr.tag != "call"
                          or statements[0].expr.value != "indicator"):
        raise PineError("first executable statement must be indicator(...)")

    def check(expr, root=False):
        if expr.tag in {"name", "history"}:
            name = expr.value if expr.tag == "name" else expr.value[0]
            if name not in declared:
                raise expr.token.error(f"unresolved identifier: {name}")
        if expr.tag == "call":
            bounds = NATIVE.get(expr.value)
            if bounds is None:
                raise expr.token.error(f"unsupported function: {expr.value}")
            if not bounds[0] <= len(expr.args) <= bounds[1]:
                raise expr.token.error(f"unsupported arity for {expr.value}")
            if expr.value != "indicator" and any(a.tag == "kw" for a in expr.args):
                raise expr.token.error(f"named arguments unsupported for {expr.value}")
            if not root and expr.value in {"indicator", "plot", "log.info"}:
                raise expr.token.error(f"{expr.value} must be a top-level statement")
        for arg in expr.args:
            check(arg)

    def constant(expr):
        return (expr.tag in {"lit", "number"}
                or expr.tag == "name" and expr.value in constants
                or expr.tag in {"unary", "binary", "choice"} and all(map(constant, expr.args)))

    for i, stmt in enumerate(statements):
        check(stmt.expr, root=stmt.name is None)
        if stmt.name is None:
            if stmt.expr.tag != "call" or stmt.expr.value not in {"indicator", "plot", "log.info"}:
                raise stmt.token.error("expected an indicator, plot, log, or assignment")
            args = stmt.expr.args
            if stmt.expr.value == "plot" and len(args) == 2:
                arg = args[1]
                if arg.tag != "lit" or type(arg.value) is not str:
                    raise arg.token.error("plot title must be a literal string")
            if i and stmt.expr.value == "indicator":
                raise stmt.token.error("duplicate indicator declaration")
        elif stmt.mode in {"=", "var", "varip", "const"}:
            if stmt.name in declared:
                raise stmt.token.error(f"duplicate declaration: {stmt.name}")
            if stmt.name in {"na", "true", "false", "var", "varip", "if", "for", "while", "else",
                            "switch", "and", "or", "not", "type", "method", "import", "const"} | TYPES:
                raise stmt.token.error(f"reserved variable name: {stmt.name}")
            if stmt.mode == "const":
                if not constant(stmt.expr):
                    raise stmt.token.error("const initializer cannot depend on runtime values")
                constants.add(stmt.name)
            declared.add(stmt.name)
        elif stmt.name in constants:
            raise stmt.token.error(f"cannot reassign const variable: {stmt.name}")
        elif stmt.name not in declared or stmt.name in BUILTINS:
            raise stmt.token.error(f"cannot reassign undeclared or built-in variable: {stmt.name}")
    return Program(tuple(statements), indicator_options(statements[0].expr))
