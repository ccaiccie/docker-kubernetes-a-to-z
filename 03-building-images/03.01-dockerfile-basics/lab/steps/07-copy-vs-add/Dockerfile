FROM alpine:latest
# COPY copies the archive as-is.
COPY site.tar.gz /copy/
# ADD automatically extracts a local tar archive.
ADD site.tar.gz /add/
CMD ["sh", "-c", "echo copy:; find /copy | sort; echo add:; find /add | sort"]
