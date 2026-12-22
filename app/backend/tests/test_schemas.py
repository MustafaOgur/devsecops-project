from datetime import UTC, datetime

from app.models import Todo
from app.schemas import TodoRead


def test_todo_read_is_built_from_orm_object():
    created_at = datetime(2026, 1, 1, tzinfo=UTC)
    todo = Todo(id=1, title="süt al", completed=False, created_at=created_at)

    result = TodoRead.model_validate(todo)

    assert result == TodoRead(
        id=1, title="süt al", completed=False, created_at=created_at
    )
