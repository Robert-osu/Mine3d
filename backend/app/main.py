from fastapi import FastAPI, HTTPException
from pydantic import BaseModel, Field, BeforeValidator
from typing import Annotated

def strip_and_check(v):
    if isinstance(v, str):
        v = v.strip()
        if not v:
            raise ValueError("имя не должно состоять из пробелов")
    return v

Username = Annotated[
    str, 
    BeforeValidator(strip_and_check),
    Field(min_length=3, max_length=20),
]


players: dict[int, dict] = {}
usernames: set[str] = set()
next_player_id = 1000001

class PlayerCreate(BaseModel):
    username: Username

app = FastAPI(
    title="Mine3d API",
    description="Backend service for Mine3d",
    version="0.1.0"
)

@app.get("/health")
def health_check():
    return {
        "status": "ok",
        "service": "mines3d-backend"
    }

@app.post("/players", status_code=201)
def create_player(player: PlayerCreate):
    if player.username in usernames:
        raise HTTPException(
            status_code=409,
            detail="Такое имя уже существует"
        )

    global next_player_id

    new_player = {
        "id": next_player_id,
        "username": player.username
    }

    players[next_player_id] = new_player
    usernames.add(player.username)
    next_player_id += 1

    return new_player

@app.get("/players/{player_id}")
def get_player(player_id: int):
    player = players.get(player_id)

    if player is None:
        raise HTTPException(
            status_code=404,
            detail="Игрок не найден"
        )
    
    return player

@app.get("/players")
def get_players_list():
    return list(players.values())

@app.delete("/players/{player_id}", status_code=204)
def delete_player(player_id: int):
    if player_id not in players:
        raise HTTPException(
            status_code=404,
            detail="Этого игрока не существует"
        )
    usernames.discard(players[player_id]["username"])
    del players[player_id]