# AWS WordPress Database Migration Project

## Overview

This project demonstrates a lift-and-shift style migration of a WordPress application between AWS environments. A WordPress application and MySQL database were deployed on a source EC2 instance, backed up using `mysqldump`, stored in Amazon S3, and restored into a separate target EC2 environment. The migration was validated by confirming that all WordPress tables and application data were successfully restored.

---

## Architecture

<img width="1536" height="1024" alt="ChatGPT Image Jun 17, 2026, 07_28_33 AM" src="https://github.com/user-attachments/assets/823bf482-436d-4544-8298-a29e6419c01d" />

---

# Technologies Used

* Amazon EC2
* Amazon S3
* IAM Roles
* Ubuntu Linux
* Apache
* PHP
* MySQL
* WordPress
* AWS CLI
* SSH

---

# Source Environment

The source environment consisted of:

* Ubuntu EC2 instance
* Apache Web Server
* PHP Runtime
* MySQL Database Server
* WordPress Application

The WordPress database was created automatically during the WordPress installation and stored in:

```text
wordpress_db
```

---

# Data Dump (Backup)

To simulate extracting data from a legacy environment, a database backup was created using:

```bash
sudo mysqldump wordpress_db > wordpress_backup.sql
```

This command exported the entire WordPress database into a SQL file.

---

# Upload Backup to Amazon S3

An S3 bucket was created to stage the migration data.

```bash
aws s3 cp wordpress_backup.sql s3://wordpress-migration-bucket/
```

The upload was verified using:

```bash
aws s3 ls s3://wordpress-migration-bucket/
```

---

# Target Environment

A second Ubuntu EC2 instance was provisioned to simulate the target environment.

Software installed:

* MySQL Server
* AWS CLI

An IAM role was attached to provide access to Amazon S3.

---

# Download Backup from S3

The backup file was downloaded from Amazon S3:

```bash
aws s3 cp s3://wordpress-migration-bucket/wordpress_backup.sql .
```

Verification:

```bash
ls -lh wordpress_backup.sql
```

---

# Create Target Database

A new database was created on the target server:

```sql
CREATE DATABASE target_wordpress_db;
```

---

# Data Load (Restore)

The database backup was restored into the target database:

```bash
sudo mysql target_wordpress_db < wordpress_backup.sql
```

---

# Migration Validation

Connected to MySQL:

```bash
sudo mysql
```

Selected the target database:

```sql
USE target_wordpress_db;
```

Displayed tables:

```sql
SHOW TABLES;
```

Successfully restored the following WordPress tables:

* wp_commentmeta
* wp_comments
* wp_links
* wp_options
* wp_postmeta
* wp_posts
* wp_term_relationships
* wp_term_taxonomy
* wp_termmeta
* wp_terms
* wp_usermeta
* wp_users

A total of 12 WordPress tables were successfully restored.

---

# Application Migration

After restoring the database, Apache, PHP, and WordPress were installed on the target EC2 instance to prepare for application validation and user acceptance testing (UAT).

This step simulates how organizations verify that applications function correctly after migration before performing a production cutover.

---

# Key Concepts Learned

* EC2 provisioning and management
* Linux administration
* SSH connectivity
* IAM role-based authentication
* MySQL backup and recovery
* Amazon S3 object storage
* Database migration workflows
* Data validation techniques
* Application migration concepts
* User Acceptance Testing (UAT)

---

# Project Workflow

```
Source EC2
(Ubuntu + WordPress + MySQL)
            │
            ▼
mysqldump
            │
            ▼
wordpress_backup.sql
            │
            ▼
Amazon S3
            │
            ▼
Target EC2
(Ubuntu + MySQL)
            │
            ▼
target_wordpress_db
            │
            ▼
Validation
            │
            ▼
Application Testing
```

---

# Future Improvements

* Infrastructure as Code with Terraform
* Automated backups using AWS Backup
* Database migration using AWS DMS
* CI/CD integration with Jenkins
* Containerization with Docker
* Kubernetes deployment with Amazon EKS
* Multi-AZ architecture for high availability
* Monitoring with CloudWatch
* DNS management with Route 53

---

# Skills Demonstrated

* AWS EC2
* Amazon S3
* IAM Roles
* Ubuntu Linux
* Apache
* PHP
* MySQL
* WordPress
* AWS CLI
* SSH
* Database Backup and Restore
* Application Migration
* Validation and Testing

---

# Outcome

Successfully simulated a lift-and-shift migration by exporting a WordPress database from a source EC2 instance, storing the backup in Amazon S3, restoring the database on a target EC2 instance, and validating that all WordPress tables and application data were successfully migrated.
