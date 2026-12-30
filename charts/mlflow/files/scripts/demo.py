"""demo.enabled: a small experiment with wines, the best model in the registry, and a few traces of an assistant.
Uses the data that scikit-learn brings, so nothing is downloaded. Does nothing if the experiment is already there."""
import os
import sys
import time

os.environ.setdefault("MPLCONFIGDIR", "/tmp/matplotlib")
import matplotlib

matplotlib.use("Agg")
import mlflow
from matplotlib import pyplot
from mlflow.models import infer_signature
from sklearn.datasets import load_wine
from sklearn.linear_model import LogisticRegression
from sklearn.metrics import ConfusionMatrixDisplay, accuracy_score, f1_score
from sklearn.model_selection import train_test_split
from sklearn.pipeline import make_pipeline
from sklearn.preprocessing import StandardScaler

NAME, MODEL = "Wine: which grape?", "wine-grape"
client = mlflow.MlflowClient()
for _ in range(100):
    try:
        there = client.get_experiment_by_name(NAME)
        break
    except Exception as e:
        print("chart: waiting for MLflow:", str(e)[:120], flush=True)
        time.sleep(5)
else:
    sys.exit("chart: MLflow does not answer")
if there and there.tags.get("chart.demo") == "complete":
    print("chart: the demo is already there")
    sys.exit()

experiment = mlflow.set_experiment(NAME).experiment_id
for old in client.search_runs([experiment]):  # what an earlier try left behind
    client.delete_run(old.info.run_id)


def learner(columns, strength):
    return make_pipeline(StandardScaler(), LogisticRegression(C=strength, max_iter=2000)), list(data.data.columns[:columns])


data = load_wine(as_frame=True)
x, x_test, y, y_test = train_test_split(data.data, data.target, test_size=0.4, random_state=7, stratify=data.target)
best = (0, None, None)
for columns, strength in [(1, 0.01), (2, 0.1), (3, 1.0), (5, 1.0), (8, 1.0), (13, 1.0)]:
    with mlflow.start_run(run_name=f"{columns} measurements"):
        model, use = learner(columns, strength)
        mlflow.log_params({"measurements": columns, "strength": strength, "rows": len(x)})
        for step in range(1, 6):  # how it gets better with more data
            part = learner(columns, strength)[0].fit(x[use][: step * len(x) // 5], y[: step * len(x) // 5])
            mlflow.log_metric("accuracy", accuracy_score(y_test, part.predict(x_test[use])), step=step)
        model.fit(x[use], y)
        guess = model.predict(x_test[use])
        score = f1_score(y_test, guess, average="macro")
        mlflow.log_metric("f1", score)
        figure, axes = pyplot.subplots()
        ConfusionMatrixDisplay.from_predictions(y_test, guess, ax=axes)
        mlflow.log_figure(figure, "mistakes.png")
        pyplot.close(figure)
        info = mlflow.sklearn.log_model(model, name="model", signature=infer_signature(x[use], guess), input_example=x[use].head(2), pip_requirements=["scikit-learn"])
        if score > best[0]:
            best = (score, info.model_uri, use)
        print(f"chart: {columns} measurements, f1 {score:.3f}", flush=True)
version = mlflow.register_model(best[1], MODEL)
client.set_registered_model_alias(MODEL, "champion", version.version)
print(f"chart: {MODEL} version {version.version} is the champion, f1 {best[0]:.3f}", flush=True)

answer = mlflow.pyfunc.load_model(f"models:/{MODEL}@champion").predict(x_test[best[2]].head(3))
print("chart: the champion, loaded from the registry, says", [str(data.target_names[int(a)]) for a in answer], flush=True)
mlflow.set_experiment("Assistant of the wine shop")
for question, text in [("Which wine goes with fish?", "A light white wine."), ("Do you deliver on Saturdays?", "Yes, until noon."), ("Is this one dry?", "Yes.")]:
    with mlflow.start_span(name="answer", span_type="CHAIN") as span:
        span.set_inputs({"question": question})
        with mlflow.start_span(name="look it up", span_type="RETRIEVER") as inner:
            inner.set_inputs({"question": question})
            time.sleep(0.05)
            inner.set_outputs(["page 4 of the catalogue"])
        span.set_outputs({"answer": text})
mlflow.flush_trace_async_logging()
client.set_experiment_tag(experiment, "chart.demo", "complete")
print("chart: the demo is ready", flush=True)
