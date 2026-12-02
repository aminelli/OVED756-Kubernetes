# ===========================================
# Stage 1 - BUILD
# ===========================================

FROM maven:3.9-eclipse-temurin-21 AS builder

WORKDIR /app

COPY pom.xml .
RUN mvn dependency:go-offline -B


COPY src ./src
RUN mvn clean package -DskipTests -B

# ===========================================
# Stage 1 - Runtime
# ===========================================

FROM eclipse-temurin:21-jre-alpine

# Utente non-root per sicurezza
RUN addgroup -S appgroup && adduser -S appuser -G appgroup

# RUN addgroup -S appgroup && useradd --system --gid appgroup appuser && chown -R appuse:appgroup /app

USER appuser

WORKDIR /app

# Copia solo il jar dallo stage 1 ove stata eseguita la compilazione

COPY --from=builder /app/target/*.jar app.jar

# RUN apt-get update && apt-get install -y nano htop net-tools

EXPOSE 8080
ENV JAVA_OPTS="-Xms512m -Xmx1024m"
ENV SPRING_PROFILES_ACTIVE=prod

ENTRYPOINT [ "sh", "-c", "java $JAVA_OPTS -jar app.jar" ]



# EVENTUALE SECRET
# RUN --mount=type=secret,id=pipconf,target=./pip.conf \
#     pip install --no-cache-dir -r requirements.txt
# 
# docker build `
#   --secret id=pipconf,src=pip.conf `
#   -t python-webapp:1.0 .