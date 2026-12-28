"""Download model weights at install time. Runtime inference stays local."""
import whisper
from demucs.pretrained import get_model

whisper.load_model("base.en",device="cpu")
get_model("htdemucs")
