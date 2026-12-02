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
    Field(min_length=6, max_length=16),
]

players = {}
next_player_id = 1000001

class PlayerCreate(BaseModel):
    username: Username

app = FastAPI(
    title="Mine3d API",
    description="Backend service for Mine3d",
    version="0.1.0"
)

@app.get("/health")
async def health_check():
    return {
        "status": "ok",
        "service": "mines3d-backend"
    }

@app.post("/players", status_code=201)
async def create_player(player: PlayerCreate):
    global next_player_id

    new_player = {
        "id": next_player_id,
        "username": player.username
    }

    players[new_player["id"]] = new_player
    next_player_id += 1

    return new_player

@app.get("/players/{player_id}")
async def get_player(player_id: int):
    if players[player_id]:
        return players[player_id]["username"]
    
    raise HTTPException(
        status_code=404,
        detail="Player not found"
    )