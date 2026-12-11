#!/usr/bin/env python3
# ES: Enciende el enchufe inteligente Tapo P110 que alimenta la caja USB de los discos de copia.
# EN: Turns on the Tapo P110 smart plug that powers the USB enclosure of the backup disks.
# IT: Accende la presa smart Tapo P110 che alimenta il box USB dei dischi di backup.
# ----------------------------------------------------------------------
from tapo import ApiClient
import asyncio, os

def load_secrets():
    d={}
    with open("/root/.backup-secrets") as f:
        for line in f:
            if "=" in line:
                k,v=line.strip().split("=",1)
                d[k]=v.strip("\"'")
    return d

async def main():
    sec=load_secrets()
    print(f"Accendo P110 {sec['TAPO_IP']}...")
    client = ApiClient(sec["TAPO_USERNAME"], sec["TAPO_PASSWORD"])
    p110 = await client.p110(sec["TAPO_IP"])
    await p110.on()
    print("P110 accesa - tutto ok")

asyncio.run(main())
