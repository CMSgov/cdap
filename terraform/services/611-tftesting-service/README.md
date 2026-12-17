# ECR Terraservice

This service is established for testing a cohesive provisioning and deployment of an ECR stored image and ECS hosted service. 

Each image category gets its own repository to support fully immutable tags. 
Currently, CDAP images are used only in the non-prod context.

The use of config does not have to be a list of services, as this terraservice pattern could be used to configure a single service at a time. 

## EFS

The service mounts an EFS file system from `modules/efs` at `/mnt/efs`. The file system runs with `allow_anonymous_access = false`, so the mount only works because the task mounts with `iam = "ENABLED"` through an access point and the service module grants the EFS client actions to the task role. The app writes and reads a file on every loop and reports the result as the `cdap.efs_test.write` metric. `GET /efs-test` runs the same check on demand. 

To verify after an apply, look for `EFS write test succeeded` in the task logs or the metric in Datadog. 
