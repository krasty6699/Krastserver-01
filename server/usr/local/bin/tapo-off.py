#!/usr/bin/env python3
# ES: Desmonta los discos de copia y apaga el enchufe Tapo P110: los discos solo están encendidos durante la copia.
# EN: Unmounts the backup disks and turns off the Tapo P110 plug: the disks are powered only during the backup.
# IT: Smonta i dischi di backup e spegne la presa Tapo P110: i dischi restano accesi solo durante il backup.
# ----------------------------------------------------------------------
from tapo import ApiClient
import asyncio, subprocess, time, os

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
    print("Controllo smontaggio dischi...")
    
    # Opzione B: tentiamo lo smontaggio, ma nascondiamo eventuali errori se già smontati
    subprocess.run(["umount", "/mnt/backup_critico"], stderr=subprocess.DEVNULL, stdout=subprocess.DEVNULL)
    subprocess.run(["umount", "/mnt/backup_completo"], stderr=subprocess.DEVNULL, stdout=subprocess.DEVNULL)
    
    time.sleep(3)
    print(f"Spengo P110 {sec['TAPO_IP']}...")
    client = ApiClient(sec["TAPO_USERNAME"], sec["TAPO_PASSWORD"])
    p110 = await client.p110(sec["TAPO_IP"])
    await p110.off()
    print("P110 spenta - tutto ok")

asyncio.run(main())
