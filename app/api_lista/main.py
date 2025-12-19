# app/api_lista/main.py
from datetime import datetime
import os
from dotenv import load_dotenv
from fastapi import FastAPI, Depends
from pydantic import BaseModel
from sqlalchemy import create_engine, Column, Integer, Float, DateTime
from sqlalchemy.orm import declarative_base, sessionmaker, Session

# --- CONFIGURACIÓN DB (Misma conexión) ---
load_dotenv()
DB_USER = os.getenv("DB_USER", "postgres")
DB_PASSWORD = os.getenv("DB_PASSWORD", "postgres")
DB_HOST = os.getenv("DB_HOST", "localhost")
DB_NAME = os.getenv("DB_NAME", "iot_suelo")
engine = create_engine(f"postgresql+psycopg2://{DB_USER}:{DB_PASSWORD}@{DB_HOST}:5432/{DB_NAME}")
SessionLocal = sessionmaker(bind=engine)
Base = declarative_base()

def get_db():
    db = SessionLocal()
    try: yield db
    finally: db.close()

# --- MODELO BD (Debe ser idéntico para leer la misma tabla) ---
class SensorRegistro(Base):
    __tablename__ = "registros_sensores"
    id = Column(Integer, primary_key=True, index=True)
    nitrogeno = Column(Float); fosforo = Column(Float); potasio = Column(Float)
    temperatura = Column(Float); ph = Column(Float); humedad = Column(Float)
    creado_en = Column(DateTime, default=datetime.utcnow)

class SensorRead(BaseModel):
    id: int; nitrogeno: float; fosforo: float; potasio: float
    temperatura: float; ph: float; humedad: float; creado_en: datetime
    class Config: from_attributes = True

app = FastAPI(title="API Listado IoT")

@app.get("/sensores", response_model=list[SensorRead])
def listar_registros(db: Session = Depends(get_db)):
    return db.query(SensorRegistro).order_by(SensorRegistro.id.desc()).all()