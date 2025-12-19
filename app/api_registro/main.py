# app/api_registro/main.py
from datetime import datetime
import os
from dotenv import load_dotenv
from fastapi import FastAPI, Depends, HTTPException
from pydantic import BaseModel
from sqlalchemy import create_engine, Column, Integer, Float, DateTime
from sqlalchemy.orm import declarative_base, sessionmaker, Session

# --- CONFIGURACIÓN DB (Igual que antes) ---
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

# --- MODELO BD ---
class SensorRegistro(Base):
    __tablename__ = "registros_sensores"
    id = Column(Integer, primary_key=True, index=True)
    nitrogeno = Column(Float); fosforo = Column(Float); potasio = Column(Float)
    temperatura = Column(Float); ph = Column(Float); humedad = Column(Float)
    creado_en = Column(DateTime, default=datetime.utcnow)

# Crea tablas si no existen
try: Base.metadata.create_all(bind=engine)
except: pass

# --- SCHEMAS ---
class SensorCreate(BaseModel):
    nitrogeno: float; fosforo: float; potasio: float
    temperatura: float; ph: float; humedad: float

# --- LOGICA ---
def validar_sensor(datos):
    errores = []
    if datos.nitrogeno < 0 or datos.fosforo < 0 or datos.potasio < 0: errores.append("N,P,K >= 0")
    if not (0 <= datos.ph <= 14): errores.append("pH 0-14")
    if not (0 <= datos.humedad <= 100): errores.append("Humedad 0-100")
    return errores

app = FastAPI(title="API Registro IoT")

@app.post("/sensores")
def crear_registro(datos: SensorCreate, db: Session = Depends(get_db)):
    errores = validar_sensor(datos)
    if errores: raise HTTPException(status_code=422, detail=errores)
    registro = SensorRegistro(**datos.model_dump())
    db.add(registro); db.commit(); db.refresh(registro)
    return registro