#!/bin/bash
# install-ssh-ws.sh - One-command SSH WebSocket Tunnel Installer

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m'

# Configuration
CONFIG_DIR="/etc/ssh-websocket"
USER_DIR="$CONFIG_DIR/users"
LOG_DIR="/var/log/ssh-websocket"
WS_PORT=8080
WSS_PORT=8443

# Check if running as root
if [ "$EUID" -ne 0 ]; then
    echo -e "${RED}Please run as root${NC}"
    exit 1
fi

# Install dependencies
echo -e "${YELLOW}Installing dependencies...${NC}"
apt update -y && apt upgrade -y
apt install -y curl wget python3 python3-pip openssl jq

# Install websockify
pip3 install websockify

# Create directories
mkdir -p $CONFIG_DIR $USER_DIR $LOG_DIR

# Generate TLS certificates
echo -e "${YELLOW}Generating TLS certificates...${NC}"
openssl req -x509 -newkey rsa:4096 -keyout $CONFIG_DIR/server.key -out $CONFIG_DIR/server.crt -days 365 -nodes -subj "/CN=localhost" > /dev/null 2>&1
chmod 600 $CONFIG_DIR/server.key

# Create WebSocket services
echo -e "${YELLOW}Creating WebSocket services...${NC}"

# WebSocket service (no TLS)
cat > /etc/systemd/system/ssh-websocket.service << EOF
[Unit]
Description=SSH WebSocket Proxy
After=network.target

[Service]
Type=simple
User=root
ExecStart=/usr/local/bin/websockify $WS_PORT 127.0.0.1:22 --verbose --log-file=$LOG_DIR/websockify.log
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF

# WebSocket TLS service
cat > /etc/systemd/system/ssh-websocket-tls.service << EOF
[Unit]
Description=SSH WebSocket TLS Proxy
After=network.target

[Service]
Type=simple
User=root
ExecStart=/usr/local/bin/websockify $WSS_PORT 127.0.0.1:22 --ssl-only --cert=$CONFIG_DIR/server.crt --key=$CONFIG_DIR/server.key --verbose --log-file=$LOG_DIR/websockify-tls.log
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF

# Create user management script
cat > /usr/local/bin/sshws-user << 'EOF'
#!/bin/bash

CONFIG_DIR="/etc/ssh-websocket"
USER_DIR="$CONFIG_DIR/users"

case "$1" in
    add)
        username=$2
        if [ -z "$username" ]; then
            echo "Usage: sshws-user add <username>"
            exit 1
        fi
        
        # Generate random password
        password=$(openssl rand -base64 12 | tr -d '/+=' | cut -c1-12)
        
        # Create user
        useradd -m -s /bin/false $username
        echo "$username:$password" | chpasswd
        
        # Save user info
        echo "{\"username\": \"$username\", \"password\": \"$password\", \"created\": \"$(date)\"}" > $USER_DIR/$username.json
        
        echo "User $username created successfully!"
        echo "Password: $password"
        echo "WebSocket URL: ws://your-server-ip:$WS_PORT"
        echo "WebSocket TLS URL: wss://your-server-ip:$WSS_PORT"
        ;;
    delete)
        username=$2
        if [ -z "$username" ]; then
            echo "Usage: sshws-user delete <username>"
            exit 1
        fi
        
        # Delete user
        userdel -r $username > /dev/null 2>&1
        rm -f $USER_DIR/$username.json
        
        echo "User $username deleted successfully!"
        ;;
    list)
        echo "SSH WebSocket Users:"
        echo "===================="
        for user_file in $USER_DIR/*.json; do
            if [ -f "$user_file" ]; then
                username=$(jq -r '.username' $user_file)
                password=$(jq -r '.password' $user_file)
                created=$(jq -r '.created' $user_file)
                echo "Username: $username | Password: $password | Created: $created"
            fi
        done
        ;;
    *)
        echo "Usage: sshws-user {add|delete|list} [username]"
        echo "  add <username>    - Create a new user"
        echo "  delete <username> - Delete a user"
        echo "  list              - List all users"
        exit 1
        ;;
esac
EOF

chmod +x /usr/local/bin/sshws-user

# Configure firewall
echo -e "${YELLOW}Configuring firewall...${NC}"
if command -v ufw &> /dev/null; then
    ufw allow $WS_PORT/tcp
    ufw allow $WSS_PORT/tcp
    ufw allow 22/tcp
fi

# Start services
echo -e "${YELLOW}Starting services...${NC}"
systemctl daemon-reload
systemctl enable ssh-websocket ssh-websocket-tls
systemctl start ssh-websocket ssh-websocket-tls

# Get public IP
PUBLIC_IP=$(curl -s ifconfig.me)

# Display configuration
echo -e "${GREEN}"
echo "================================================"
echo "    SSH WebSocket Tunnel Installation Complete    "
echo "================================================"
echo -e "${CYAN}"
echo "WebSocket URL: ws://$PUBLIC_IP:$WS_PORT"
echo "WebSocket TLS URL: wss://$PUBLIC_IP:$WSS_PORT"
echo ""
echo "User Management:"
echo "  Add user: sshws-user add <username>"
echo "  Delete user: sshws-user delete <username>"
echo "  List users: sshws-user list"
echo ""
echo "For HTTP Injector on Android:"
echo "  Protocol: SSH"
echo "  Server: $PUBLIC_IP"
echo "  Port: $WSS_PORT (TLS) or $WS_PORT (no TLS)"
echo "  Use WebSocket: Yes"
echo "  WebSocket Host: Your domain or IP"
echo "  WebSocket Port: $WSS_PORT (TLS) or $WS_PORT (no TLS)"
echo "================================================"
echo -e "${NC}"
