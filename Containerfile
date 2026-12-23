# Step 1: Start from a minimal Alpine Linux image
FROM alpine:3.19

# Step 2: Install the headless Java 17 runtime
RUN apk add --no-cache openjdk17-jre-headless

# Step 3: Set the working directory
WORKDIR /app

# Step 4: Copy in the JAR built by Maven
COPY target/secure-hello-world-*.jar app.jar

# Step 5: Run as a non-root user
RUN addgroup -S stackbill && adduser -S mithun -G stackbill \
    && chown -R mithun:stackbill /app
USER mithun

# Step 6: Start the application
ENTRYPOINT ["java", "-jar", "app.jar"]
