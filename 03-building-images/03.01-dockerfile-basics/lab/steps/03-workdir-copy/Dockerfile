FROM alpine:latest
# WORKDIR creates the directory if it doesn't exist and makes it the current directory.
WORKDIR /app
# A relative COPY destination is relative to WORKDIR, so this lands in /app/greeting.txt.
COPY greeting.txt .
# A relative WORKDIR is relative to the previous one: /app/config
WORKDIR config
RUN echo "debug=false" > app.conf
CMD ["sh", "-c", "echo \"pwd=$(pwd)\"; find /app -type f | sort; cat /app/greeting.txt"]
