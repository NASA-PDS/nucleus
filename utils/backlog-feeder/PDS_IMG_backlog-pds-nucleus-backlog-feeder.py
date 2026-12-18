# PDS_IMG / backlog. Rendered from terraform/terraform-modules/test-data/dags/template-pds-nucleus-backlog-feeder.py
# with the values Terraform would use. Upload as is to the MWAA DAG bucket:
#   dags/PDS_IMG/PDS_IMG_backlog-pds-nucleus-backlog-feeder.py
#
# =============================================================================
# SETTINGS: everything you might need to check or change is in this block.
# =============================================================================

# --- Identity (set by Terraform) ---------------------------------------------
PDS_NODE_NAME = "PDS_IMG"
PDS_DATA_SOURCE_NAME = "backlog"
FEEDER_DAG_ID = "PDS_IMG_backlog-pds-nucleus-backlog-feeder"

# The DAG this one triggers, one prefix at a time.
BACKLOG_PROCESSOR_DAG_ID = "PDS_IMG_backlog-pds-nucleus-s3-backlog-processor"

# The DAG whose queued and running runs are counted before feeding more.
VALIDATE_AND_HARVEST_DAG_ID = "PDS_IMG_backlog-pds-validate-and-harvest"

# Airflow Variable (JSON) holding the bucket and the ordered prefix list:
#   {"s3_bucket_name": "<bucket>", "prefixes": ["<prefix 1>", "<prefix 2>"]}
# Read on every check, so it can be edited at any time without redeploying.
PREFIX_LIST_VARIABLE = "pds_nucleus_backlog_feeder_pds_img_backlog"

AWS_REGION = "us-west-2"

# --- Pacing (edit here) ------------------------------------------------------
# How often to check. The checks below decide whether a check triggers anything.
SCHEDULE = "17 */2 * * *"  # every 2 hours, at minute 17

# Trigger the next prefix only when this many validate-and-harvest runs, or
# fewer, are queued or running. At about 40 batches an hour (500 MiB/s
# Provisioned EFS), 150 runs is about 3-4 hours of work left: enough to cover
# the time the next prefix takes to list, load into the database and dispatch.
LOW_WATER = 150

# =============================================================================
# END OF SETTINGS
# =============================================================================
#
# Backlog feeder DAG
#
# Triggers the S3 backlog processor DAG one prefix at a time, with gaps, so
# Airflow never holds more than about one prefix's worth of
# validate-and-harvest runs. Meant for running a long backlog unattended.
#
# How it works
#   - Runs on SCHEDULE.
#   - Reads the ordered prefix list from the Airflow Variable PREFIX_LIST_VARIABLE.
#   - Does nothing on a check if:
#       * a backlog processor run is still queued or running, or
#       * more than LOW_WATER validate-and-harvest runs are queued or running.
#   - Otherwise triggers the backlog processor for the next prefix in the list
#     not yet triggered.
#
# Progress is derived from Airflow itself: each prefix is triggered with a
# fixed run_id (feeder__...), so a prefix counts as done once that run exists.
# No state to keep, and safe to pause and unpause.
#
# Not counted: other pipelines (for example realtime), products not yet
# dispatched by the completion checker, and failed runs.
#
# Control
#   - Stop feeding: pause this DAG. Runs already triggered keep going.
#   - Add, remove or reorder prefixes: edit the Variable.
#   - Re-run a prefix: delete its feeder__... run of the backlog processor DAG.
#   - Check now instead of waiting for the schedule: trigger this DAG by hand.

import hashlib
import logging
import re
from datetime import datetime, timedelta

from airflow.providers.standard.operators.trigger_dagrun import TriggerDagRunOperator
from airflow.sdk import DAG, Variable, task

ACTIVE_STATES = ["queued", "running"]

log = logging.getLogger(__name__)


def run_id_for(prefix: str) -> str:
    """A fixed, valid run_id per prefix: readable tail plus a short hash."""
    tail = re.sub(r"[^A-Za-z0-9_.~:+-]", "_", prefix.strip("/"))[-60:]
    digest = hashlib.md5(prefix.encode()).hexdigest()[:10]
    return f"feeder__{digest}__{tail}"


with DAG(
    dag_id=FEEDER_DAG_ID,
    schedule=SCHEDULE,
    start_date=datetime(2026, 12, 1),
    catchup=False,
    max_active_runs=1,
    # Lets the templated conf below render as a dict, not a string.
    render_template_as_native_obj=True,
    tags=["pds", "nucleus", PDS_NODE_NAME, PDS_DATA_SOURCE_NAME, "feeder"],
    default_args={"retries": 2, "retry_delay": timedelta(minutes=5)},
) as dag:

    @task.short_circuit
    def pick_next_prefix(**context):
        ti = context["ti"]
        settings = Variable.get(PREFIX_LIST_VARIABLE, deserialize_json=True)
        bucket = settings["s3_bucket_name"]
        prefixes = settings["prefixes"]

        # Check 1: is a prefix still being listed into SQS?
        backlog_active = ti.get_dr_count(dag_id=BACKLOG_PROCESSOR_DAG_ID, states=ACTIVE_STATES)
        if backlog_active:
            log.info("A backlog processor run is still active (%d); waiting.", backlog_active)
            return None

        # Check 2: is there still plenty of work queued?
        validate_active = ti.get_dr_count(dag_id=VALIDATE_AND_HARVEST_DAG_ID, states=ACTIVE_STATES)
        if validate_active > LOW_WATER:
            log.info("%d validate-and-harvest runs active (> %d); waiting.", validate_active, LOW_WATER)
            return None

        # Walk the list in order and stop at the first prefix not yet
        # triggered, so a long list costs one lookup per prefix already done,
        # not one per prefix in the list.
        position, prefix = next(
            (
                (i, p) for i, p in enumerate(prefixes)
                if ti.get_dr_count(dag_id=BACKLOG_PROCESSOR_DAG_ID, run_ids=[run_id_for(p)]) == 0
            ),
            (None, None),
        )
        if prefix is None:
            log.info("All %d prefixes have been triggered. Pause this DAG.", len(prefixes))
            return None

        log.info(
            "%d validate-and-harvest runs active; triggering prefix %d of %d: %s",
            validate_active, position + 1, len(prefixes), prefix,
        )
        return {
            "run_id": run_id_for(prefix),
            "conf": {
                "s3_bucket_name": bucket,
                "s3_bucket_prefixes": [prefix],
                "aws_region": AWS_REGION,
            },
        }

    picked = pick_next_prefix()

    trigger_backlog = TriggerDagRunOperator(
        task_id="Trigger_Backlog_Processor",
        trigger_dag_id=BACKLOG_PROCESSOR_DAG_ID,
        trigger_run_id="{{ ti.xcom_pull(task_ids='pick_next_prefix')['run_id'] }}",
        conf="{{ ti.xcom_pull(task_ids='pick_next_prefix')['conf'] }}",
        wait_for_completion=False,
        skip_when_already_exists=True,
    )

    picked >> trigger_backlog
