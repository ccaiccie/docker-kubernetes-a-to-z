FROM alpine:latest
# RUN executes once, while the image is being built. Its result is saved in the image.
RUN date -u +%H:%M:%S > /built-at.txt
# CMD executes every time a container starts.
CMD ["sh", "-c", "echo \"built at $(cat /built-at.txt), running at $(date -u +%H:%M:%S)\""]
