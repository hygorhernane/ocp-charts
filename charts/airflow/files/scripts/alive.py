# Has this pod's program reported to the database in the last two minutes? alive.py DagProcessorJob | TriggererJob
import os, socket, subprocess, sys
import psycopg2

url = subprocess.check_output([sys.executable, "-I", "-S", "/scripts/address.py", "database"], text=True).strip().replace("+psycopg2", "")
me = [socket.getfqdn(), socket.gethostname(), socket.gethostbyname(socket.gethostname())]
with psycopg2.connect(url, connect_timeout=5) as c, c.cursor() as q:
    q.execute("select count(*) from job where job_type=%s and hostname=any(%s) and latest_heartbeat > now() - interval '120 seconds'", (sys.argv[1], me))
    sys.exit(0 if q.fetchone()[0] else 1)
