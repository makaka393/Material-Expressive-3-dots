"""Калькулятор: модель без размышлений путает счёт («120 км/ч за 2 ч 15 мин — 300 км», eval 2026-11-16) — пусть
считает здесь. Только числа и + - * / // % ** и скобки, плюс sqrt, round, abs, pi; разбор через ast, без eval."""
import ast
import math
import operator

from . import register
from .base import Result, Tool

OPS = {ast.Add: operator.add, ast.Sub: operator.sub, ast.Mult: operator.mul, ast.Div: operator.truediv,
       ast.FloorDiv: operator.floordiv, ast.Mod: operator.mod, ast.Pow: operator.pow,
       ast.USub: operator.neg, ast.UAdd: operator.pos}
FUNCS = {"sqrt": math.sqrt, "round": round, "abs": abs, "min": min, "max": max, "log": math.log, "sin": math.sin,
         "cos": math.cos, "tan": math.tan}
NAMES = {"pi": math.pi, "e": math.e}


def evaluate(expr: str) -> float:
    def ev(n):
        if isinstance(n, ast.Expression):
            return ev(n.body)
        if isinstance(n, ast.Constant) and isinstance(n.value, (int, float)) and not isinstance(n.value, bool):
            return n.value
        if isinstance(n, ast.BinOp) and type(n.op) in OPS:
            a, b = ev(n.left), ev(n.right)
            if isinstance(n.op, ast.Pow) and abs(b) > 100:
                raise ValueError("слишком большая степень")
            return OPS[type(n.op)](a, b)
        if isinstance(n, ast.UnaryOp) and type(n.op) in OPS:
            return OPS[type(n.op)](ev(n.operand))
        if isinstance(n, ast.Call) and isinstance(n.func, ast.Name) and n.func.id in FUNCS and not n.keywords:
            return FUNCS[n.func.id](*map(ev, n.args))
        if isinstance(n, ast.Name) and n.id in NAMES:
            return NAMES[n.id]
        raise ValueError("не выражение")
    expr = expr.replace("×", "*").replace("÷", "/").replace("^", "**").replace(",", ".").replace("−", "-")
    return ev(ast.parse(expr, mode="eval"))


def fmt(v) -> str:
    if isinstance(v, float) and v.is_integer() and abs(v) < 1e15:
        v = int(v)
    return (f"{v:.6g}" if isinstance(v, float) else str(v)).replace(".", ",")


async def calc(args):
    expr = str(args.get("expression") or "").strip()
    try:
        v = evaluate(expr)
    except (ValueError, SyntaxError, TypeError, ZeroDivisionError, OverflowError) as e:
        return Result(False, f"Не посчитать: {expr}", data=f"ошибка: {e}")
    return Result(True, f"{expr} = {fmt(v)}", data=f"{expr} = {fmt(v)}")


register(Tool("calc", "Посчитать точно: expression — арифметика (числа, + - * / ** %, скобки, sqrt). Любой счёт с "
              "числами — сюда, не в уме («2 часа 15 минут по 120 км/ч» → 120*2.25)",
              {"expression": {"type": "string"}}, ["expression"], calc))
