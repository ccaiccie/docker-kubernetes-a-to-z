FROM alpine:latest
# ARG exists only while building. Override it with --build-arg.
ARG BUILD_COLOR=blue
# ENV is saved in the image and is present in every container.
ENV APP_MODE=production
RUN echo "color at build time: $BUILD_COLOR" > /build-color.txt
CMD ["sh", "-c", "echo \"APP_MODE=$APP_MODE BUILD_COLOR=${BUILD_COLOR:-<unset>}\"; cat /build-color.txt"]
